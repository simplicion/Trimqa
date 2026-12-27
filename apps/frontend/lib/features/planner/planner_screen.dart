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
                    'Master Calendar & Batches',
                    style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
                  ),
                ),
                if (calendars.isEmpty)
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
                                        projectCalendars.length == 1
                                            ? 'Master Calendar · ${selected.displayName}'
                                            : selected.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                    if (projectCalendars.length > 1) ...[
                                      const SizedBox(width: 6),
                                      Text(
                                        '${projectCalendars.length} batches',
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
                            key: const Key('calendar.extendBtn'),
                            tooltip: 'Extend master calendar',
                            onPressed: () {
                              final full = ref.read(calendarDetailProvider(selected.id)).valueOrNull ?? selected;
                              context.push('/planner/new', extra: full);
                            },
                            style: IconButton.styleFrom(
                              backgroundColor: AppTheme.surface,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(color: AppTheme.borderSubtle),
                              ),
                            ),
                            icon: Icon(Icons.fast_forward_rounded, size: 20, color: AppTheme.primary),
                          ),
                        ],
                      ),
                    ),
                    if (collisionCount > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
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
