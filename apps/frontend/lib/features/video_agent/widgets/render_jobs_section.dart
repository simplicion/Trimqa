import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'cli_agents_sheet.dart';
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
  final Set<String> _seenActiveJobIds = <String>{};
  final Set<String> _promptedQuotaJobIds = <String>{};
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
    final activeIds = jobs.where((j) => j.isActive).map((j) => j.id).toSet();
    _seenActiveJobIds.addAll(activeIds);

    final newlyQuotaFailed = jobs.where((j) =>
        j.isFailed &&
        j.isQuotaExhausted &&
        _seenActiveJobIds.contains(j.id) &&
        !_promptedQuotaJobIds.contains(j.id)).toList();
    if (newlyQuotaFailed.isNotEmpty) {
      final failed = newlyQuotaFailed.first;
      _promptedQuotaJobIds.add(failed.id);
      _seenActiveJobIds.remove(failed.id);
      unawaited(CliAgentsManagerSheet.showManager(context, projectId: failed.projectId));
    }

    final hasActive = activeIds.isNotEmpty;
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

  /// Guarantees one visible card per family (`rootJobId`) and collapses any legacy
  /// duplicate standalone failures sharing the same calendar piece or prompt in a project.
  List<VideoRenderJob> _deduplicateFamilies(List<VideoRenderJob> list) {
    final seenRoots = <String>{};
    final seenFailedContent = <String>{};
    final out = <VideoRenderJob>[];
    for (final job in list) {
      if (!seenRoots.add(job.rootJobId)) {
        continue;
      }
      if (job.isFailed && !job.isRevision && job.versionCount <= 1) {
        final pieceKey = job.calendarPieceId?.trim();
        final dedupeKey = (pieceKey != null && pieceKey.isNotEmpty)
            ? 'piece:$pieceKey'
            : 'prompt:${job.projectId ?? ""}:${job.prompt.trim().toLowerCase().replaceAll(RegExp(r"\s+"), " ")}';
        if (!seenFailedContent.add(dedupeKey)) {
          continue;
        }
      }
      out.add(job);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final asyncJobs = ref.watch(optimisticVideoRenderJobsProvider);
    final rawJobs = asyncJobs.valueOrNull ?? const <VideoRenderJob>[];
    final jobs = _deduplicateFamilies(rawJobs);
    final accountsSnap = ref.watch(videoAgentAccountsProvider).valueOrNull;
    final onlyFreeExhausted = accountsSnap?.areOnlyFreeModelsExhausted == true;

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
        if (onlyFreeExhausted) ...[
          Container(
            key: const Key('studio.freeQuotaExhaustedBanner'),
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppTheme.warning.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.warning.withValues(alpha: 0.5)),
            ),
            child: Row(
              children: [
                Icon(Icons.warning_amber_rounded, size: 18, color: AppTheme.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Free AI model credits are exhausted. Add your own AI account to continue.',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.warning),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () => CliAgentsManagerSheet.showManager(
                    context,
                    projectId: ref.read(activeVideoAgentProjectIdProvider),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.warning,
                    side: BorderSide(color: AppTheme.warning),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    minimumSize: const Size(0, 32),
                  ),
                  child: const Text('Add AI', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
        ],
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
        const SizedBox(height: 4),
        Row(
          children: [
            const Spacer(),
            TextButton.icon(
              key: const Key('studio.historyBtn'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const VideoAgentSettingsScreen()),
              ),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: const Size(0, 26),
              ),
              icon: const Icon(Icons.history_rounded, size: 14),
              label: const Text('History', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
        const SizedBox(height: 4),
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
              final colCount = constraints.maxWidth >= 300 ? 3 : 2;
              const spacing = 8.0;
              final rows = <Widget>[];
              for (int i = 0; i < visible.length; i += colCount) {
                rows.add(
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (int c = 0; c < colCount; c++) ...[
                          if (c > 0) const SizedBox(width: spacing),
                          Expanded(
                            child: (i + c < visible.length)
                                ? RenderJobStatusCard(
                                    job: visible[i + c],
                                    compactGrid: true,
                                    onCancel: visible[i + c].isActive
                                        ? () => confirmAndCancelVideoJobOptimistically(context, ref, visible[i + c])
                                        : null,
                                    onDismiss: visible[i + c].isFailed
                                        ? () => setState(() => _dismissedFailedIds.add(visible[i + c].id))
                                        : null,
                                    onRevise: visible[i + c].isCompleted
                                        ? () => ReviseVideoSheet.show(
                                              context,
                                              job: visible[i + c],
                                              projectId: visible[i + c].projectId,
                                            )
                                        : null,
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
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
