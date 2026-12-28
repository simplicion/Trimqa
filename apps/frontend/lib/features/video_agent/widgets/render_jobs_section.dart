import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'render_job_status_card.dart';
import 'render_search_filter_bar.dart';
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
  final TextEditingController _searchCtl = TextEditingController();
  String _searchQuery = '';
  RenderDateFilter _dateFilter = const RenderDateFilter();

  @override
  void dispose() {
    _pollTimer?.cancel();
    _searchCtl.dispose();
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
    final activeJobs = jobs
        .where((j) => j.isActive && matchesRenderSearchAndDate(j, _searchQuery, _dateFilter))
        .toList();
    // Keep recent failed / quota-paused renders visible on Studio (up to 48h or until dismissed)
    // so mid-render timeouts or quota drops never silently vanish from the screen.
    final recentFailed = jobs
        .where((j) {
          if (!j.isFailed || _dismissedFailedIds.contains(j.id)) return false;
          if (!matchesRenderSearchAndDate(j, _searchQuery, _dateFilter)) return false;
          final refTime = j.completedAt ?? j.updatedAt ?? j.queuedAt;
          if (refTime == null) return true;
          return now.difference(refTime).inHours <= 48;
        })
        .take(3)
        .toList();
    final recentCompleted = jobs
        .where((j) =>
            j.isCompleted &&
            j.outputVideoUrl != null &&
            matchesRenderSearchAndDate(j, _searchQuery, _dateFilter))
        .take(5)
        .toList();
    final visible = [...activeJobs, ...recentFailed, ...recentCompleted];
    final hasAnyJobs = jobs.any((j) => j.isActive || j.isFailed || (j.isCompleted && j.outputVideoUrl != null));
    if (!hasAnyJobs) {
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
        const SizedBox(height: 6),
        RenderSearchFilterBar(
          searchKey: const Key('studio.rendersSearchInput'),
          filterKey: const Key('studio.rendersDateFilterBtn'),
          controller: _searchCtl,
          searchQuery: _searchQuery,
          dateFilter: _dateFilter,
          onSearchChanged: (v) => setState(() => _searchQuery = v),
          onClearSearch: () {
            _searchCtl.clear();
            setState(() => _searchQuery = '');
          },
          onDateFilterChanged: (f) => setState(() => _dateFilter = f),
        ),
        const SizedBox(height: 8),
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(
              'No renders match the current search or date filter.',
              style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
            ),
          )
        else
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
