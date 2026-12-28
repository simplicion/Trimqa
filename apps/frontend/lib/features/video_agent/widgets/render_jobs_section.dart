import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'render_job_status_card.dart';
import 'revise_video_sheet.dart';
import 'video_agent_settings_screen.dart';
import 'video_job_actions.dart';

/// Shows live & recently completed AI 2D Studio render jobs on the Studio screen.
/// CLI engine connections now live under Profile -> Configure CLI Agents & the AI 2D Studio search selector.
class RenderJobsSection extends ConsumerStatefulWidget {
  const RenderJobsSection({super.key});

  @override
  ConsumerState<RenderJobsSection> createState() => _RenderJobsSectionState();
}

class _RenderJobsSectionState extends ConsumerState<RenderJobsSection> {
  Timer? _pollTimer;
  final Set<String> _dismissedFailedIds = <String>{};

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  void _syncPolling(List<VideoRenderJob> jobs) {
    final hasActive = jobs.any((j) => j.isActive);
    if (hasActive && _pollTimer == null) {
      _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        if (!mounted) return;
        ref.invalidate(videoRenderJobsProvider);
      });
    } else if (!hasActive && _pollTimer != null) {
      _pollTimer?.cancel();
      _pollTimer = null;
      ref.invalidate(videoAgentAccountsProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final asyncJobs = ref.watch(optimisticVideoRenderJobsProvider);
    final jobs = asyncJobs.valueOrNull ?? const <VideoRenderJob>[];

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncPolling(jobs);
    });

    final now = DateTime.now();
    final activeJobs = jobs.where((j) => j.isActive).toList();
    // Keep recent failed / quota-paused renders visible on Studio (up to 48h or until dismissed)
    // so mid-render timeouts or quota drops never silently vanish from the screen.
    final recentFailed = jobs
        .where((j) {
          if (!j.isFailed || _dismissedFailedIds.contains(j.id)) return false;
          final refTime = j.completedAt ?? j.updatedAt ?? j.queuedAt;
          if (refTime == null) return true;
          return now.difference(refTime).inHours <= 48;
        })
        .take(3)
        .toList();
    final recentCompleted = jobs.where((j) => j.isCompleted && j.outputVideoUrl != null).take(5).toList();
    final visible = [...activeJobs, ...recentFailed, ...recentCompleted];
    if (visible.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Row(
          children: [
            Text(
              activeJobs.isNotEmpty
                  ? 'Rendering Now'
                  : (recentFailed.isNotEmpty && recentCompleted.isEmpty ? 'Needs Attention' : 'AI Videos'),
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
            ),
            const Spacer(),
            TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const VideoAgentSettingsScreen()),
              ),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: const Text('History', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 4),
        for (final job in visible) ...[
          RenderJobStatusCard(
            job: job,
            onCancel: job.isActive ? () => confirmAndCancelVideoJobOptimistically(context, ref, job) : null,
            onDismiss: job.isFailed
                ? () => setState(() => _dismissedFailedIds.add(job.id))
                : null,
            onRevise: job.isCompleted
                ? () => ReviseVideoSheet.show(context, job: job, projectId: job.projectId)
                : null,
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}
