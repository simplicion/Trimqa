import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'render_job_status_card.dart';
import 'video_job_actions.dart';
import 'video_render_player_screen.dart';

/// Shows the current user's cloud 2D animation renders on the Studio screen.
/// Automatically polls every 5s ONLY while at least one job is active,
/// refreshes credits/styles when jobs finish, and alerts foreground users on completion or quota hit.
class RenderJobsSection extends ConsumerStatefulWidget {
  const RenderJobsSection({super.key});

  @override
  ConsumerState<RenderJobsSection> createState() => _RenderJobsSectionState();
}

class _RenderJobsSectionState extends ConsumerState<RenderJobsSection> {
  Timer? _pollTimer;
  Set<String> _previouslyActiveIds = {};

  void _syncPolling(List<VideoRenderJob> jobs) {
    final activeIds = jobs.where((j) => j.isActive).map((j) => j.id).toSet();
    final newlyFinishedIds = _previouslyActiveIds.difference(activeIds);
    _previouslyActiveIds = activeIds;

    if (newlyFinishedIds.isNotEmpty && mounted) {
      ref.invalidate(videoAgentAccountsProvider);
      ref.invalidate(videoAgentStylesProvider);
      final finished = jobs.where((j) => newlyFinishedIds.contains(j.id)).firstOrNull;
      if (finished != null) {
        final messenger = ScaffoldMessenger.maybeOf(context);
        if (finished.isCompleted && finished.outputVideoUrl != null) {
          messenger?.showSnackBar(
            SnackBar(
              content: const Text('Your 2D video is ready!'),
              action: SnackBarAction(
                label: 'Watch',
                onPressed: () {
                  if (!mounted) return;
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => VideoRenderPlayerScreen(job: finished)),
                  );
                },
              ),
            ),
          );
        } else if (finished.isQuotaExhausted) {
          messenger?.showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF92400E),
              content: Text(
                finished.progressMessage ?? 'AI credits exhausted. Switch account or wait for quota reset.',
              ),
              action: SnackBarAction(
                label: 'Continue',
                textColor: const Color(0xFFFDE68A),
                onPressed: () {
                  if (mounted) resumeOrSwitchAccountForJob(context, ref, finished);
                },
              ),
            ),
          );
        }
      }
    }

    if (activeIds.isNotEmpty && _pollTimer == null) {
      _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        if (mounted) ref.invalidate(videoRenderJobsProvider);
      });
    } else if (activeIds.isEmpty && _pollTimer != null) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final asyncJobs = ref.watch(videoRenderJobsProvider);
    final jobs = asyncJobs.valueOrNull ?? const <VideoRenderJob>[];

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncPolling(jobs);
    });

    if (jobs.isEmpty) return const SizedBox.shrink();

    final visible = jobs.take(4).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        Row(
          children: [
            const Text(
              'Cloud 2D Videos',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            IconButton(
              icon: const Icon(Icons.refresh_rounded, size: 18),
              tooltip: 'Refresh',
              onPressed: () => ref.invalidate(videoRenderJobsProvider),
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (final job in visible) ...[
          RenderJobStatusCard(
            job: job,
            onCancel: job.isActive
                ? () async {
                    await ref.read(videoAgentApiProvider).cancelJob(job.id);
                    ref.invalidate(videoRenderJobsProvider);
                  }
                : null,
            onRevise: job.isCompleted
                ? () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => VideoRenderPlayerScreen(job: job)),
                    )
                : null,
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}
