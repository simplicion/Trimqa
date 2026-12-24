import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'render_job_status_card.dart';
import 'video_render_player_screen.dart';

/// Shows the current user's cloud 2D animation renders on the Studio screen.
/// Automatically polls every 5s ONLY while at least one job is active.
class RenderJobsSection extends ConsumerStatefulWidget {
  const RenderJobsSection({super.key});

  @override
  ConsumerState<RenderJobsSection> createState() => _RenderJobsSectionState();
}

class _RenderJobsSectionState extends ConsumerState<RenderJobsSection> {
  Timer? _pollTimer;

  void _syncPolling(List<VideoRenderJob> jobs) {
    final hasActive = jobs.any((j) => j.isActive);
    if (hasActive && _pollTimer == null) {
      _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        if (mounted) ref.invalidate(videoRenderJobsProvider);
      });
    } else if (!hasActive && _pollTimer != null) {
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
