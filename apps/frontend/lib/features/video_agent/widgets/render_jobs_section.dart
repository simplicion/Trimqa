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

/// Shows live & recently completed AI 2D Studio render jobs on the Studio screen in a responsive grid.
/// One card represents each video family (latest version + full revision history via sheet).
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

  /// Guarantees one visible card per family (`rootJobId`) even across optimistic patches/revisions.
  List<VideoRenderJob> _deduplicateFamilies(List<VideoRenderJob> list) {
    final seen = <String>{};
    final out = <VideoRenderJob>[];
    for (final job in list) {
      final key = job.rootJobId;
      if (seen.add(key)) {
        out.add(job);
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final asyncJobs = ref.watch(optimisticVideoRenderJobsProvider);
    final rawJobs = asyncJobs.valueOrNull ?? const <VideoRenderJob>[];
    final jobs = _deduplicateFamilies(rawJobs);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncPolling(jobs);
    });

    final now = DateTime.now();
    final activeJobs = jobs
        .where((j) => j.isActive && matchesRenderSearchAndDate(j, _searchQuery, _dateFilter))
        .toList();
    final recentFailed = jobs
        .where((j) {
          if (!j.isFailed || _dismissedFailedIds.contains(j.id)) return false;
          if (!matchesRenderSearchAndDate(j, _searchQuery, _dateFilter)) return false;
          final refTime = j.completedAt ?? j.updatedAt ?? j.queuedAt;
          if (refTime == null) return true;
          return now.difference(refTime).inHours <= 48;
        })
        .take(4)
        .toList();
    final recentCompleted = jobs
        .where((j) =>
            j.isCompleted &&
            j.outputVideoUrl != null &&
            matchesRenderSearchAndDate(j, _searchQuery, _dateFilter))
        .take(8)
        .toList();
    final visible = _deduplicateFamilies([...activeJobs, ...recentFailed, ...recentCompleted]);
    final hasAnyJobs = jobs.any((j) => j.isActive || j.isFailed || (j.isCompleted && j.outputVideoUrl != null));
    if (!hasAnyJobs) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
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
        const SizedBox(height: 10),
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(
              'No renders match the current search or date filter.',
              style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
            ),
          )
        else
          LayoutBuilder(
            builder: (ctx, constraints) {
              final twoCols = constraints.maxWidth >= 320;
              if (!twoCols) {
                return Column(
                  children: [
                    for (final job in visible) ...[
                      RenderJobStatusCard(
                        job: job,
                        compactGrid: false,
                        onCancel: job.isActive ? () => confirmAndCancelVideoJobOptimistically(context, ref, job) : null,
                        onDismiss: job.isFailed ? () => setState(() => _dismissedFailedIds.add(job.id)) : null,
                        onRevise: job.isCompleted ? () => ReviseVideoSheet.show(context, job: job, projectId: job.projectId) : null,
                      ),
                      const SizedBox(height: 10),
                    ],
                  ],
                );
              }
              final rows = <Widget>[];
              for (int i = 0; i < visible.length; i += 2) {
                final left = visible[i];
                final right = (i + 1 < visible.length) ? visible[i + 1] : null;
                rows.add(
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: RenderJobStatusCard(
                            job: left,
                            compactGrid: true,
                            onCancel: left.isActive ? () => confirmAndCancelVideoJobOptimistically(context, ref, left) : null,
                            onDismiss: left.isFailed ? () => setState(() => _dismissedFailedIds.add(left.id)) : null,
                            onRevise: left.isCompleted ? () => ReviseVideoSheet.show(context, job: left, projectId: left.projectId) : null,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: right != null
                              ? RenderJobStatusCard(
                                  job: right,
                                  compactGrid: true,
                                  onCancel: right.isActive ? () => confirmAndCancelVideoJobOptimistically(context, ref, right) : null,
                                  onDismiss: right.isFailed ? () => setState(() => _dismissedFailedIds.add(right.id)) : null,
                                  onRevise: right.isCompleted ? () => ReviseVideoSheet.show(context, job: right, projectId: right.projectId) : null,
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
                );
              }
              return Column(children: rows);
            },
          ),
      ],
    );
  }
}
