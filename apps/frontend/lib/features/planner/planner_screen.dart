import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/services/active_tasks_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/universal_skeleton.dart';
import '../../data/models/content_calendar.dart';
import '../dashboard/studio_dashboard_screen.dart';
import '../projects/project_provider.dart';
import 'calendar_detail_screen.dart';
import 'planner_providers.dart';

/// Calendar tab: loads the active content calendar directly with a dropdown selector
/// bottom sheet to switch between project calendars or generate a new one.
class PlannerScreen extends ConsumerStatefulWidget {
  const PlannerScreen({super.key});

  @override
  ConsumerState<PlannerScreen> createState() => _PlannerScreenState();
}

class _PlannerScreenState extends ConsumerState<PlannerScreen> {
  String? _selectedCalendarId;
  String? _lastProjectId;

  ContentCalendar _resolveSelected(List<ContentCalendar> calendars) {
    if (_selectedCalendarId != null) {
      final hit = calendars.where((c) => c.id == _selectedCalendarId).firstOrNull;
      if (hit != null) return hit;
    }
    return calendars.where((c) => c.status == CalendarStatus.active).firstOrNull ?? calendars.first;
  }

  Future<void> _openCalendarPickerSheet(
    BuildContext context,
    List<ContentCalendar> calendars,
    ContentCalendar active,
  ) async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      builder: (ctx) => Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.72),
        padding: EdgeInsets.fromLTRB(18, 12, 18, MediaQuery.of(ctx).padding.bottom + 20),
        decoration: const BoxDecoration(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppSheetGrabHandle(),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.calendar_month_rounded, color: AppTheme.primary, size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Select Content Calendar',
                    style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    context.push('/planner/new');
                  },
                  icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                  label: const Text('New'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: calendars.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (_, idx) {
                  final c = calendars[idx];
                  final isSelected = c.id == active.id;
                  return InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => Navigator.pop(ctx, c.id),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppTheme.primary.withValues(alpha: 0.10)
                            : AppTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isSelected ? AppTheme.primary : AppTheme.borderSubtle,
                          width: isSelected ? 1.4 : 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  c.displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${c.totalPieces} pieces · ${fmtDate(c.startDate)} – ${fmtDate(c.endDate)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          StatusChip(label: c.status.label, color: c.status.color),
                          if (isSelected) ...[
                            const SizedBox(width: 8),
                            Icon(Icons.check_circle_rounded, color: AppTheme.primary, size: 18),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (chosen != null && mounted && chosen != _selectedCalendarId) {
      setState(() => _selectedCalendarId = chosen);
    }
  }

  @override
  Widget build(BuildContext context) {
    final calendars = ref.watch(calendarsProvider);
    final projectId = ref.watch(activeProjectProvider).valueOrNull?.id;
    if (projectId != _lastProjectId) {
      _lastProjectId = projectId;
      _selectedCalendarId = null;
    }
    final activeJobId = projectId != null ? ref.watch(activeAutopilotJobProvider(projectId)) : null;

    return Scaffold(
      appBar: workspaceAppBar(context, ref),
      body: Column(
        children: [
          if (projectId != null && activeJobId != null)
            _ActiveAutopilotBanner(projectId: projectId, jobId: activeJobId),
          Expanded(
            child: AsyncBody<List<ContentCalendar>>(
              value: calendars,
              skeleton: SkeletonType.projects,
              onRetry: () => ref.invalidate(calendarsProvider),
              builder: (all) {
                final projectCalendars =
                    all.where((c) => projectId == null || c.projectId == projectId).toList();
                if (projectCalendars.isEmpty) {
                  return EmptyView(
                    icon: Icons.calendar_month_rounded,
                    title: 'No content calendars yet',
                    message: 'Generate a month of platform-ready ideas from your brand in about a minute.',
                    actionLabel: 'Generate calendar',
                    onAction: () => context.push('/planner/new'),
                  );
                }

                final selected = _resolveSelected(projectCalendars);
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              key: const Key('calendar.selectorDropdown'),
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => _openCalendarPickerSheet(context, projectCalendars, selected),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: AppTheme.surface,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: AppTheme.borderSubtle),
                                ),
                                child: Row(
                                  children: [
                                    Icon(Icons.calendar_month_rounded, size: 17, color: AppTheme.primary),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        selected.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                    if (projectCalendars.length > 1) ...[
                                      const SizedBox(width: 6),
                                      Text(
                                        '${projectCalendars.length}',
                                        style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                                      ),
                                    ],
                                    const SizedBox(width: 4),
                                    Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: AppTheme.textSecondary),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filledTonal(
                            tooltip: 'Generate calendar',
                            onPressed: () => context.push('/planner/new'),
                            style: IconButton.styleFrom(
                              backgroundColor: AppTheme.surface,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(color: AppTheme.borderSubtle),
                              ),
                            ),
                            icon: Icon(Icons.auto_awesome_rounded, size: 19, color: AppTheme.primary),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: CalendarDetailScreen(
                        calendarId: selected.id,
                        embedded: true,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ActiveAutopilotBanner extends ConsumerWidget {
  const _ActiveAutopilotBanner({required this.projectId, required this.jobId});
  final String projectId;
  final String jobId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statusAsync = ref.watch(activeAutopilotJobStatusProvider((projectId: projectId, jobId: jobId)));
    final job = statusAsync.valueOrNull;

    final progress = job?.progress ?? 0;
    final stageLabel = job?.stageLabel ?? 'Writing calendar in background…';

    if (job != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(activeTasksProvider.notifier).upsert(
              ActiveTaskItem(
                id: 'swarm:$jobId',
                kind: 'calendar_swarm',
                title: 'Content Calendar Sprint',
                stage: stageLabel,
                progress: progress,
                status: job.isDone
                    ? ActiveTaskStatus.completed
                    : job.isFailed
                        ? ActiveTaskStatus.failed
                        : ActiveTaskStatus.running,
                updatedAt: DateTime.now(),
                route: '/planner',
                errorMessage: job.errorMessage,
              ),
            );
      });
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.accent.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Autonomous Swarm Active ($progress%)',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppTheme.accent),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                ),
                onPressed: () => context.push('/planner/new'),
                child: const Text('View Live'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            stageLabel,
            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress > 0 ? progress / 100 : null,
              minHeight: 4,
              backgroundColor: AppTheme.accent.withValues(alpha: 0.15),
              color: AppTheme.accent,
            ),
          ),
        ],
      ),
    );
  }
}
