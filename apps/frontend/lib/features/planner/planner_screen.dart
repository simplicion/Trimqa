import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_provider.dart';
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

  @override
  Widget build(BuildContext context) {
    ref.watch(themeModeProvider);
    final calendars = ref.watch(calendarsProvider);
    final activeProject = ref.watch(activeProjectProvider).valueOrNull;
    final projectId = activeProject?.id;
    if (projectId != _lastProjectId) {
      _lastProjectId = projectId;
      _selectedCalendarId = null;
    }

    return Scaffold(
      appBar: workspaceAppBar(context, ref),
      body: Column(
        children: [
          if (activeProject?.isBillingPaused == true)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              color: AppTheme.warning.withValues(alpha: 0.16),
              child: Row(
                children: [
                  Icon(Icons.pause_circle_filled_rounded, color: AppTheme.warning, size: 19),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Project paused — Pay ₹$kExtraProjectPriceInr/mo to generate or auto-publish.',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => context.push('/billing'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.warning,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('Pay ₹650', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                  ),
                ],
              ),
            ),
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
                final masterData = projectId != null ? ref.watch(masterCalendarProvider(projectId)).valueOrNull : null;
                final masterPieces = (masterData?['pieces'] as List?) ?? const [];
                final collisionCount = masterPieces.where((p) => p is Map && p['slotCollision'] == true).length;
                return Column(
                  children: [
                    if (collisionCount > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: AppTheme.warning.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppTheme.warning.withValues(alpha: 0.4)),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.warning_amber_rounded, size: 15, color: AppTheme.warning),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '$collisionCount overlapping same-day platform slot${collisionCount == 1 ? '' : 's'} detected across batches.',
                                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.warning),
                                ),
                              ),
                            ],
                          ),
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
