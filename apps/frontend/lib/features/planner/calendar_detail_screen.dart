import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/providers.dart';
import '../../core/state/optimistic_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/audit_timestamps.dart';
import '../../core/widgets/ai_command_edit_bar.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/universal_skeleton.dart';
import '../../data/models/autopilot.dart';
import '../../data/models/content_calendar.dart';
import '../../data/models/platform.dart';
import '../../data/models/social_account.dart';
import '../../data/models/vault_item.dart';
import '../library/vault_provider.dart';
import '../projects/project_provider.dart';
import 'carousel_sheet.dart';
import 'piece_clips_section.dart';
import 'planner_providers.dart';
import '../video_agent/models/video_agent_models.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/calendar_ai_automation_sheet.dart';
import '../video_agent/widgets/create_2d_video_sheet.dart';
import '../video_agent/widgets/video_render_player_screen.dart';

/// Calendar detail (web `content-calendar/[id]`):
/// Interactive Date Grid view, stats, goals, pillars, and Master SOP production sheets.
class CalendarDetailScreen extends ConsumerStatefulWidget {
  const CalendarDetailScreen({
    super.key,
    required this.calendarId,
    this.embedded = false,
    this.initialPieceId,
  });
  final String calendarId;
  final bool embedded;
  final String? initialPieceId;

  @override
  ConsumerState<CalendarDetailScreen> createState() => _CalendarDetailScreenState();
}

class _CalendarDetailScreenState extends ConsumerState<CalendarDetailScreen> {
  DateTime? _selectedDate;
  late DateTime _displayedMonth;
  bool _monthInitialized = false;
  bool _aiMultiSelectMode = false;
  final Set<String> _selectedPieceIds = {};

  @override
  void didUpdateWidget(covariant CalendarDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.calendarId != widget.calendarId) {
      _monthInitialized = false;
      _selectedDate = null;
      _aiMultiSelectMode = false;
      _selectedPieceIds.clear();
    }
  }

  void _toggleAiSelectMode() {
    setState(() {
      _aiMultiSelectMode = !_aiMultiSelectMode;
      if (!_aiMultiSelectMode) _selectedPieceIds.clear();
    });
  }

  void _toggleDayPieces(List<CalendarPiece> piecesOnDay) {
    final ids = piecesOnDay.where((p) => p.id.isNotEmpty).map((p) => p.id).toList();
    if (ids.isEmpty) return;
    setState(() {
      final anySelected = ids.any(_selectedPieceIds.contains);
      if (anySelected) {
        _selectedPieceIds.removeAll(ids);
      } else {
        // Items are checked by default when selecting a date
        _selectedPieceIds.addAll(ids);
      }
    });
  }

  Future<void> _showDateItemsSheet(
    DateTime initialDate,
    List<CalendarPiece> allPieces,
    CalendarAutomationOverview? overview,
  ) async {
    final byDate = <DateTime, List<CalendarPiece>>{};
    for (final p in allPieces) {
      if (p.dateScheduled == null) continue;
      final d = DateTime(p.dateScheduled!.year, p.dateScheduled!.month, p.dateScheduled!.day);
      byDate.putIfAbsent(d, () => []).add(p);
    }
    final sortedDates = byDate.keys.toList()..sort();
    if (sortedDates.isEmpty) return;

    var activeDate = DateTime(initialDate.year, initialDate.month, initialDate.day);
    if (!byDate.containsKey(activeDate)) activeDate = sortedDates.first;

    // Seed selection across dates: preserve current selection; if a date had zero selected items yet, leave or default-check initialDate.
    final localSelection = <String>{..._selectedPieceIds};
    final initialDayPieces = byDate[activeDate] ?? const <CalendarPiece>[];
    if (!initialDayPieces.any((p) => localSelection.contains(p.id))) {
      localSelection.addAll(initialDayPieces.map((p) => p.id));
    }

    final updated = await showModalBottomSheet<Set<String>>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final piecesOnDay = byDate[activeDate] ?? const <CalendarPiece>[];
          final textCount = piecesOnDay.where((p) => classifyCalendarPieceType(p) == 'text').length;
          final carouselCount = piecesOnDay.where((p) => classifyCalendarPieceType(p) == 'carousel').length;
          final videoCount = piecesOnDay.where((p) => classifyCalendarPieceType(p) == 'video').length;
          final summaryParts = <String>[
            if (textCount > 0) '$textCount Text',
            if (carouselCount > 0) '$carouselCount Carousel',
            if (videoCount > 0) '$videoCount Video',
          ];

          return Padding(
            padding: EdgeInsets.fromLTRB(
              18,
              14,
              18,
              MediaQuery.of(ctx).padding.bottom + 18,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const AppSheetGrabHandle(),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(Icons.event_note_rounded, color: AppTheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            DateFormat('EEEE, MMM d, yyyy').format(activeDate),
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                          Text(
                            summaryParts.isEmpty ? '${piecesOnDay.length} item(s)' : summaryParts.join(' · '),
                            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        setModalState(() {
                          final allChecked = piecesOnDay.isNotEmpty && piecesOnDay.every((p) => localSelection.contains(p.id));
                          if (allChecked) {
                            localSelection.removeAll(piecesOnDay.map((p) => p.id));
                          } else {
                            localSelection.addAll(piecesOnDay.map((p) => p.id));
                          }
                        });
                      },
                      child: Text(
                        piecesOnDay.isNotEmpty && piecesOnDay.every((p) => localSelection.contains(p.id))
                            ? 'Uncheck All'
                            : 'Check All',
                      ),
                    ),
                  ],
                ),
                if (sortedDates.length > 1) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: sortedDates.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (_, idx) {
                        final d = sortedDates[idx];
                        final dayItems = byDate[d] ?? const <CalendarPiece>[];
                        final checkedCount = dayItems.where((p) => localSelection.contains(p.id)).length;
                        final isCurrent = d == activeDate;
                        return ChoiceChip(
                          label: Text(
                            '${DateFormat('MMM d').format(d)} ($checkedCount/${dayItems.length})',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          selected: isCurrent,
                          onSelected: (_) => setModalState(() {
                            activeDate = d;
                          }),
                          selectedColor: AppTheme.primary,
                          labelStyle: TextStyle(
                            color: isCurrent ? Colors.white : AppTheme.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: piecesOnDay.length,
                    itemBuilder: (_, idx) {
                      final p = piecesOnDay[idx];
                      final kind = classifyCalendarPieceType(p);
                      final kindLabel = kind == 'video'
                          ? 'Video Post'
                          : kind == 'carousel'
                              ? 'Carousel Post'
                              : 'Text Post';
                      final checked = localSelection.contains(p.id);
                      final auto = overview?.byPieceId[p.id];
                      final titleOrDesc = p.headline.trim().isNotEmpty
                          ? p.headline.trim()
                          : (p.adCopyFull.trim().isNotEmpty ? p.adCopyFull.trim() : '(Untitled $kindLabel)');
                      return CheckboxListTile(
                        value: checked,
                        onChanged: (v) {
                          setModalState(() {
                            if (v == true) {
                              localSelection.add(p.id);
                            } else {
                              localSelection.remove(p.id);
                            }
                          });
                        },
                        dense: true,
                        activeColor: AppTheme.primary,
                        title: Text(
                          titleOrDesc,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          [
                            kindLabel,
                            if (p.platform.isNotEmpty) p.platform,
                            if (kind == 'text') 'IG excluded',
                            if (auto != null && auto.enabled) auto.shortStatusLabel,
                          ].join(' · '),
                          style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: () => Navigator.of(ctx).pop(localSelection),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text('Apply (${piecesOnDay.where((p) => localSelection.contains(p.id)).length}/${piecesOnDay.length} on day · ${localSelection.length} total)'),
                ),
              ],
            ),
          );
        },
      ),
    );

    if (updated != null && mounted) {
      setState(() {
        _selectedPieceIds
          ..clear()
          ..addAll(updated);
      });
    }
  }

  Future<void> _openPieceIn2dStudio(ContentCalendar calendar, CalendarPiece piece) =>
      openCalendarPieceIn2dStudio(context, ref, calendar, piece);

  Future<void> _openAddContentSheet(ContentCalendar c, {DateTime? initialDate}) async {
    final created = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      builder: (_) => AddContentPieceSheet(calendar: c, initialDate: initialDate ?? DateTime.now()),
    );
    if (created == true && mounted) {
      ref.invalidate(calendarDetailProvider(c.id));
    }
  }

  Future<void> _showAutomationOverviewSheet(ContentCalendar c, CalendarAutomationOverview initialOverview) =>
      showCalendarAutomationOverviewSheet(context, c, initialOverview);

  void _selectAllPieces(ContentCalendar c) {
    final allIds = c.pieces.where((p) => p.id.isNotEmpty).map((p) => p.id).toSet();
    if (allIds.isEmpty) return;
    setState(() {
      if (allIds.every(_selectedPieceIds.contains)) {
        _selectedPieceIds.clear();
      } else {
        _selectedPieceIds
          ..clear()
          ..addAll(allIds);
      }
    });
  }

  Future<void> _deleteSelectedPieces(ContentCalendar c) async {
    final ids = _selectedPieceIds.where((id) => c.pieces.any((p) => p.id == id)).toList();
    if (ids.isEmpty) return;
    final ok = await confirm(
      context,
      title: 'Delete ${ids.length} item${ids.length == 1 ? '' : 's'}?',
      message: 'Selected calendar item(s) and any pending un-published automations for them will be deleted.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await ref.read(inFlightActionsProvider.notifier).runExclusive(
      'calendar:bulk-delete:${c.id}',
      () async {
        try {
          final res = await ref.read(socialApiProvider).bulkDeleteCalendarPieces(c.id, ids);
          if (!mounted) return;
          setState(() {
            _aiMultiSelectMode = false;
            _selectedPieceIds.clear();
          });
          ref.invalidate(calendarDetailProvider(c.id));
          ref.invalidate(calendarsProvider);
          ref.invalidate(videoAgentCalendarAutomationsProvider(c.id));
          if (c.projectId != null) {
            ref.invalidate(masterCalendarProvider(c.projectId!));
          }
          showSuccess(
            context,
            'Deleted ${res.deletedCount} item${res.deletedCount == 1 ? '' : 's'}.',
          );
        } catch (e) {
          if (mounted) showError(context, e);
        }
      },
    );
  }

  Future<void> _openAiAutomationSheet(ContentCalendar c, CalendarAutomationOverview? overview) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final autoByPiece = overview?.byPieceId ?? const <String, VideoCalendarAutomation>{};
    final selectedPieces = c.pieces.where((p) => _selectedPieceIds.contains(p.id)).toList();
    final eligiblePieces = selectedPieces.where((p) {
      if (p.dateScheduled != null) {
        final d = DateTime(p.dateScheduled!.year, p.dateScheduled!.month, p.dateScheduled!.day);
        if (d.isBefore(today)) return false;
      }
      final a = autoByPiece[p.id];
      return a == null || !a.enabled || a.status == 'DISABLED';
    }).toList();
    if (eligiblePieces.isEmpty) {
      showInfo(context, 'Selected dates are either in the past or already automated.');
      return;
    }
    final saved = await CalendarAiAutomationSheet.show(
      context,
      calendarId: c.id,
      pieces: eligiblePieces,
      overview: overview,
    );
    if (saved == true && mounted) {
      setState(() {
        _aiMultiSelectMode = false;
        _selectedPieceIds.clear();
      });
      ref.invalidate(videoAgentCalendarAutomationsProvider(c.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('AI Auto Post enabled for ${eligiblePieces.length} item(s).')),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _displayedMonth = DateTime(DateTime.now().year, DateTime.now().month, 1);
  }

  void _initMonthFromCalendar(ContentCalendar c) {
    if (_monthInitialized) return;
    _monthInitialized = true;
    final targetId = widget.initialPieceId?.trim();
    if (targetId != null && targetId.isNotEmpty) {
      final matched = c.pieces.where((p) => p.id == targetId && p.dateScheduled != null).firstOrNull;
      if (matched != null && matched.dateScheduled != null) {
        final d = matched.dateScheduled!;
        _selectedDate = DateTime(d.year, d.month, d.day);
        _displayedMonth = DateTime(d.year, d.month, 1);
        return;
      }
    }
    for (final p in c.pieces) {
      if (p.dateScheduled != null) {
        _displayedMonth = DateTime(p.dateScheduled!.year, p.dateScheduled!.month, 1);
        return;
      }
    }
    if (c.startDate != null) {
      _displayedMonth = DateTime(c.startDate!.year, c.startDate!.month, 1);
    }
  }

  void _prevMonth() {
    setState(() {
      _displayedMonth = DateTime(_displayedMonth.year, _displayedMonth.month - 1, 1);
    });
  }

  void _nextMonth() {
    setState(() {
      _displayedMonth = DateTime(_displayedMonth.year, _displayedMonth.month + 1, 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cal = ref.watch(calendarDetailProvider(widget.calendarId));
    final calendar = cal.valueOrNull;
    if (calendar != null) {
      _initMonthFromCalendar(calendar);
    }
    final autoOverview = ref.watch(optimisticCalendarAutomationsProvider(widget.calendarId)).valueOrNull;
    final automationByPieceId = autoOverview?.byPieceId ?? const <String, VideoCalendarAutomation>{};

    Widget buildMenu(ContentCalendar c) => PopupMenuButton<String>(
          color: AppTheme.surfaceElevated,
          onSelected: (v) async {
            if (v == 'extend') {
              context.push('/planner/new', extra: c);
            } else if (v == 'delete') {
              if (!await confirm(context,
                  title: 'Delete calendar?',
                  message: 'All ${c.totalPieces} pieces are removed.',
                  action: 'Delete',
                  destructive: true)) {
                return;
              }
              if (!mounted) return;
              await ref.read(inFlightActionsProvider.notifier).runExclusive(
                'calendar:delete:${c.id}',
                () async {
                  ref.read(optimisticDeletedCalendarIdsProvider.notifier).update((s) => {...s, c.id});
                  final go = GoRouter.of(this.context);
                  if (!widget.embedded && go.canPop()) {
                    go.pop();
                  }
                  try {
                    await ref.read(socialApiProvider).deleteCalendar(c.id);
                    ref.invalidate(calendarsProvider);
                  } catch (e) {
                    ref.read(optimisticDeletedCalendarIdsProvider.notifier).update((s) => {...s}..remove(c.id));
                    showGlobalError('Could not delete calendar: ${errorText(e)}');
                  }
                },
              );
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'extend', child: Text('Extend for next period')),
            PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: AppTheme.error))),
          ],
        );

    final body = AsyncBody<ContentCalendar>(
      value: cal,
      skeleton: SkeletonType.calendar,
      onRetry: () => ref.invalidate(calendarDetailProvider(widget.calendarId)),
      builder: (c) => RefreshIndicator(
        onRefresh: () async => ref.invalidate(calendarDetailProvider(widget.calendarId)),
        child: ListView(
          padding: EdgeInsets.fromLTRB(16, widget.embedded ? 4 : 8, 16, 48),
          children: [
            // Compact Overview card
            SectionCard(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(Icons.calendar_month_rounded, color: AppTheme.primary, size: 19),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Content Calendar',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (widget.embedded) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.add_rounded, size: 20),
                        tooltip: 'Add post / carousel / video',
                        onPressed: () => _openAddContentSheet(c, initialDate: _selectedDate),
                      ),
                      buildMenu(c),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    '${c.totalPieces} pieces',
                    if (c.reelsCount > 0) '${c.reelsCount} reels',
                    if (c.carouselsCount > 0) '${c.carouselsCount} carousels',
                    if (c.postsCount > 0) '${c.postsCount} posts',
                    if (c.calendarDuration != null) c.calendarDuration!,
                  ].join(' · '),
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: AppTheme.textSecondary),
                ),
                AuditMicroLine(
                  padding: const EdgeInsets.only(top: 4),
                  fontSize: 10,
                  text: buildAuditSummary(
                    createdAt: c.createdAt,
                    updatedAt: c.updatedAt,
                    createdVerb: 'Created',
                    updatedVerb: 'Updated',
                  ),
                ),
                if (c.contentPillars.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    c.contentPillars.join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                  ),
                ],
              ]),
            ),

            if (c.pieces.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: EmptyView(
                  icon: Icons.event_available_rounded,
                  title: 'No items yet',
                  message: 'Add a Text Post, Carousel, or Video to any date.',
                  actionLabel: 'Add Content',
                  onAction: () => _openAddContentSheet(c, initialDate: _selectedDate),
                ),
              ),

            // AI Auto Post Multi-Date Toolbar
            if (c.pieces.isNotEmpty) ...[
              const SizedBox(height: 10),
              _AiCalendarToolbar(
                multiSelectMode: _aiMultiSelectMode,
                selectedPieces: c.pieces.where((p) => _selectedPieceIds.contains(p.id)).toList(),
                allPieces: c.pieces,
                automations: autoOverview?.automations ?? const [],
                onToggleSelectMode: _toggleAiSelectMode,
                onToggleSelectAll: () => _selectAllPieces(c),
                onConfigureAutomation: () => _openAiAutomationSheet(c, autoOverview),
                onDeleteSelected: () => _deleteSelectedPieces(c),
                onInspectDateMore: (date, _) => _showDateItemsSheet(date, c.pieces, autoOverview),
                onOpenOverview: autoOverview != null ? () => _showAutomationOverviewSheet(c, autoOverview) : null,
              ),
            ],

            // Date Grid View (only view)
            if (c.pieces.isNotEmpty) ...[
              const SizedBox(height: 10),
              _CalendarDateGrid(
                calendar: c,
                displayedMonth: _displayedMonth,
                onPrevMonth: _prevMonth,
                onNextMonth: _nextMonth,
                selectedDate: _selectedDate,
                onSelectDate: (d) => setState(() => _selectedDate = d),
                aiSelectMode: _aiMultiSelectMode,
                selectedPieceIds: _selectedPieceIds,
                automationByPieceId: automationByPieceId,
                onToggleDayPieces: _toggleDayPieces,
                onAddOnDate: (d) => _openAddContentSheet(c, initialDate: d),
                onOpenMoreForDate: (d, _) => _showDateItemsSheet(d, c.pieces, autoOverview),
                onCreate2dForPiece: (p) => _openPieceIn2dStudio(c, p),
              ),
            ],
          ],
        ),
      ),
    );

    if (widget.embedded) return body;

    return Scaffold(
      appBar: AppBar(
        title: Text(calendar?.displayName ?? 'Calendar'),
        actions: [
          if (calendar != null)
            IconButton(
              icon: const Icon(Icons.add_rounded),
              tooltip: 'Add post / carousel / video',
              onPressed: () => _openAddContentSheet(calendar, initialDate: _selectedDate),
            ),
          if (cal.hasValue) buildMenu(cal.value!),
        ],
      ),
      body: body,
    );
  }
}

/// Interactive 7-day calendar date grid with status and format indicators.
class _CalendarDateGrid extends StatelessWidget {
  const _CalendarDateGrid({
    required this.calendar,
    required this.displayedMonth,
    required this.onPrevMonth,
    required this.onNextMonth,
    required this.selectedDate,
    required this.onSelectDate,
    this.aiSelectMode = false,
    this.selectedPieceIds = const {},
    this.automationByPieceId = const {},
    this.onToggleDayPieces,
    this.onAddOnDate,
    this.onOpenMoreForDate,
    this.onCreate2dForPiece,
  });

  final ContentCalendar calendar;
  final DateTime displayedMonth;
  final VoidCallback onPrevMonth;
  final VoidCallback onNextMonth;
  final DateTime? selectedDate;
  final ValueChanged<DateTime> onSelectDate;
  final bool aiSelectMode;
  final Set<String> selectedPieceIds;
  final Map<String, VideoCalendarAutomation> automationByPieceId;
  final ValueChanged<List<CalendarPiece>>? onToggleDayPieces;
  final ValueChanged<DateTime>? onAddOnDate;
  final void Function(DateTime date, List<CalendarPiece> pieces)? onOpenMoreForDate;
  final ValueChanged<CalendarPiece>? onCreate2dForPiece;

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final daysInMonth = DateUtils.getDaysInMonth(displayedMonth.year, displayedMonth.month);
    final firstWeekday = DateTime(displayedMonth.year, displayedMonth.month, 1).weekday; // 1 = Mon, 7 = Sun
    final leadingSlots = firstWeekday - 1;
    final totalSlots = leadingSlots + daysInMonth;

    return SectionCard(
      padding: EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Month navigation header
        Row(children: [
          Icon(Icons.calendar_month_rounded, color: AppTheme.primary, size: 20),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              DateFormat('MMMM yyyy').format(displayedMonth),
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
          ),
          IconButton(
            icon: Icon(Icons.chevron_left_rounded),
            tooltip: 'Previous month',
            onPressed: onPrevMonth,
          ),
          IconButton(
            icon: Icon(Icons.chevron_right_rounded),
            tooltip: 'Next month',
            onPressed: onNextMonth,
          ),
        ]),
        SizedBox(height: 8),

        // Weekday column headers
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            for (final d in _weekdays)
              Expanded(
                child: Center(
                  child: Text(
                    d,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
              ),
          ],
        ),
        SizedBox(height: 6),

        // Date Grid with left/right swipe month switching
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragEnd: (details) {
            final vx = details.primaryVelocity ?? 0;
            if (vx.abs() < 220) return;
            if (vx > 0) {
              onPrevMonth();
            } else {
              onNextMonth();
            }
          },
          child: GridView.builder(
          shrinkWrap: true,
          physics: NeverScrollableScrollPhysics(),
          itemCount: totalSlots,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            crossAxisSpacing: 5,
            mainAxisSpacing: 5,
            childAspectRatio: 0.92,
          ),
          itemBuilder: (ctx, index) {
            if (index < leadingSlots) {
              return SizedBox.shrink();
            }
            final day = index - leadingSlots + 1;
            final date = DateTime(displayedMonth.year, displayedMonth.month, day);

            // Filter pieces on this date
            final piecesOnDay = calendar.pieces.where((p) {
              if (p.dateScheduled == null) return false;
              return p.dateScheduled!.year == date.year &&
                  p.dateScheduled!.month == date.month &&
                  p.dateScheduled!.day == date.day;
            }).toList();

            final hasPieces = piecesOnDay.isNotEmpty;
            final isSelected = selectedDate != null &&
                selectedDate!.year == date.year &&
                selectedDate!.month == date.month &&
                selectedDate!.day == date.day;
            final isAiMultiSelected = aiSelectMode &&
                hasPieces &&
                piecesOnDay.any((p) => selectedPieceIds.contains(p.id));
            final dayAutomations = piecesOnDay
                .map((p) => automationByPieceId[p.id])
                .whereType<VideoCalendarAutomation>()
                .where((a) => a.enabled && a.status != 'DISABLED')
                .toList();
            final now = DateTime.now();
            final today = DateTime(now.year, now.month, now.day);
            final isPast = date.isBefore(today);
            final isToday = date == today;
            const todayGold = Color(0xFFF59E0B);

            final hasAiAutomation = dayAutomations.isNotEmpty;
            final showAiHighlight = !isPast && hasAiAutomation;
            final allAutomated = hasPieces &&
                piecesOnDay.every((p) {
                  final a = automationByPieceId[p.id];
                  return a != null && a.enabled && a.status != 'DISABLED';
                });
            final aiHighlightColor = dayAutomations.any((a) => a.isQuotaPaused || a.isDelayed)
                ? AppTheme.warning
                : dayAutomations.any((a) => a.isPosted || a.isScheduledPost)
                    ? AppTheme.success
                    : AppTheme.accent;

            final reelsCount = piecesOnDay
                .where((p) => classifyCalendarPieceType(p) == 'video')
                .length;
            final carouselsCount =
                piecesOnDay.where((p) => classifyCalendarPieceType(p) == 'carousel').length;
            final textCount = piecesOnDay.length - reelsCount - carouselsCount;

            return InkWell(
              borderRadius: BorderRadius.circular(8),
              onLongPress: hasPieces ? () => onOpenMoreForDate?.call(date, piecesOnDay) : null,
              onTap: () {
                if (aiSelectMode) {
                  if (hasPieces) {
                    onToggleDayPieces?.call(piecesOnDay);
                  } else {
                    showInfo(context, 'No items scheduled on ${fmtDate(date)}');
                  }
                  return;
                }
                onSelectDate(date);
                if (hasPieces) {
                  showModalBottomSheet<void>(
                    context: context,
                    useRootNavigator: true,
                    isScrollControlled: true,
                    backgroundColor: AppTheme.surface,
                    builder: (_) => DayScheduleSheet(
                      calendar: calendar,
                      date: date,
                      pieces: piecesOnDay,
                      onCreate2dForPiece: onCreate2dForPiece,
                    ),
                  );
                } else {
                  onAddOnDate?.call(date);
                }
              },
              child: Container(
                decoration: BoxDecoration(
                  color: isAiMultiSelected
                      ? AppTheme.accent.withValues(alpha: 0.28)
                      : isToday
                          ? todayGold.withValues(alpha: 0.16)
                          : showAiHighlight
                              ? aiHighlightColor.withValues(alpha: 0.22)
                              : isSelected
                                  ? AppTheme.primary.withValues(alpha: 0.25)
                                  : isPast
                                      ? AppTheme.surfaceElevated.withValues(alpha: 0.35)
                                      : hasPieces
                                          ? AppTheme.primary.withValues(alpha: 0.10)
                                          : AppTheme.surfaceElevated.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isAiMultiSelected
                        ? AppTheme.accent
                        : isToday
                            ? todayGold
                            : showAiHighlight
                                ? aiHighlightColor
                                : isSelected
                                    ? AppTheme.primary
                                    : isPast
                                        ? AppTheme.border.withValues(alpha: 0.3)
                                        : hasPieces
                                            ? AppTheme.primary.withValues(alpha: 0.45)
                                            : AppTheme.border.withValues(alpha: 0.3),
                    width: (isAiMultiSelected || isToday || isSelected || showAiHighlight) ? 1.8 : 1,
                  ),
                ),
                padding: EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '$day',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: (isToday || hasPieces || showAiHighlight) ? FontWeight.bold : FontWeight.normal,
                            color: isToday
                                ? todayGold
                                : hasPieces
                                    ? AppTheme.textPrimary
                                    : AppTheme.textSecondary.withValues(alpha: 0.7),
                          ),
                        ),
                        if (isAiMultiSelected) ...[
                          SizedBox(width: 2),
                          Icon(Icons.check_circle_rounded, size: 11, color: AppTheme.accent),
                        ] else if (aiSelectMode && allAutomated && !isPast) ...[
                          SizedBox(width: 2),
                          Icon(Icons.lock_outline_rounded, size: 10, color: AppTheme.textMuted),
                        ] else if (showAiHighlight) ...[
                          SizedBox(width: 2),
                          Icon(Icons.auto_awesome_rounded, size: 11, color: aiHighlightColor),
                        ],
                      ],
                    ),
                    if (hasPieces)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (showAiHighlight)
                            Container(
                              width: 7,
                              height: 7,
                              margin: EdgeInsets.symmetric(horizontal: 1),
                              decoration: BoxDecoration(color: aiHighlightColor, shape: BoxShape.circle),
                            ),
                          if (reelsCount > 0)
                            Container(
                              width: 6,
                              height: 6,
                              margin: EdgeInsets.symmetric(horizontal: 1),
                              decoration: BoxDecoration(color: AppTheme.accent, shape: BoxShape.circle),
                            ),
                          if (carouselsCount > 0)
                            Container(
                              width: 6,
                              height: 6,
                              margin: EdgeInsets.symmetric(horizontal: 1),
                              decoration: BoxDecoration(color: AppTheme.success, shape: BoxShape.circle),
                            ),
                          if (textCount > 0)
                            Container(
                              width: 6,
                              height: 6,
                              margin: EdgeInsets.symmetric(horizontal: 1),
                              decoration: BoxDecoration(color: AppTheme.accentBlue, shape: BoxShape.circle),
                            ),
                        ],
                      )
                    else
                      SizedBox(height: 6),
                  ],
                ),
              ),
            );
          },
          ),
        ),
        SizedBox(height: 10),

        // Legend row
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            _legendDot(AppTheme.accentBlue, 'Text Post'),
            _legendDot(AppTheme.success, 'Carousel'),
            _legendDot(AppTheme.accent, 'Video'),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.auto_awesome_rounded, size: 11, color: AppTheme.success),
                SizedBox(width: 3),
                Text('AI Auto Post', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
              ],
            ),
            Text('• Tap date to view or add items',
                style: TextStyle(fontSize: 11, color: AppTheme.textSecondary, fontStyle: FontStyle.italic)),
          ],
        ),
      ]),
    );
  }

  Widget _legendDot(Color color, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
        ],
      );
}

/// Day schedule bottom sheet when a user taps a date cell in the date grid.
class DayScheduleSheet extends ConsumerStatefulWidget {
  const DayScheduleSheet({
    super.key,
    required this.calendar,
    required this.date,
    required this.pieces,
    this.onCreate2dForPiece,
  });

  final ContentCalendar calendar;
  final DateTime date;
  final List<CalendarPiece> pieces;
  final ValueChanged<CalendarPiece>? onCreate2dForPiece;

  @override
  ConsumerState<DayScheduleSheet> createState() => _DayScheduleSheetState();
}

class _DayScheduleSheetState extends ConsumerState<DayScheduleSheet> {
  bool _applyingAutomation = false;

  Future<void> _applyAutomationToNewPieces(
    List<CalendarPiece> newPieces,
    VideoCalendarAutomation template,
  ) async {
    if (_applyingAutomation || newPieces.isEmpty) return;
    setState(() => _applyingAutomation = true);
    try {
      final accountIds = template.socialAccountIds.values.toSet().toList();
      await ref.read(videoAgentApiProvider).scheduleCalendarAi2dBatch(
            calendarId: widget.calendar.id,
            calendarPieceIds: newPieces.map((p) => p.id).toList(),
            provider: template.provider ?? VideoAgentProvider.claudeCode,
            styleId: template.styleId,
            skillIds: template.skillIds,
            voiceMode: template.voiceMode,
            voiceId: template.voiceId,
            aspectRatio: template.aspectRatio,
            durationSec: template.durationSec,
            postingTime: template.postingTime,
            timezone: template.timezone,
            delayedPolicy: 'auto_publish_when_ready',
            socialAccountIds: accountIds,
          );
      ref.invalidate(videoAgentCalendarAutomationsProvider(widget.calendar.id));
      if (mounted) {
        showSuccess(context, 'Automation applied to ${newPieces.length} new item(s).');
      }
    } catch (e) {
      if (mounted) {
        showError(context, 'Could not apply automation: ${errorText(e)}');
      }
    } finally {
      if (mounted) setState(() => _applyingAutomation = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final autoOverview = ref.watch(optimisticCalendarAutomationsProvider(widget.calendar.id)).valueOrNull;
    final automationByPieceId = autoOverview?.byPieceId ?? const <String, VideoCalendarAutomation>{};
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dateOnly = DateTime(widget.date.year, widget.date.month, widget.date.day);
    final isPastDate = dateOnly.isBefore(today);

    final activeAutomations = (autoOverview?.automations ?? const <VideoCalendarAutomation>[])
        .where((a) => a.enabled && a.status != 'DISABLED')
        .toList();
    final dayActive = widget.pieces
        .map((p) => automationByPieceId[p.id])
        .whereType<VideoCalendarAutomation>()
        .where((a) => a.enabled && a.status != 'DISABLED')
        .toList();
    final templateAutomation = dayActive.firstOrNull ?? activeAutomations.lastOrNull;
    final unautomatedPieces = isPastDate
        ? const <CalendarPiece>[]
        : widget.pieces.where((p) {
            final a = automationByPieceId[p.id];
            return a == null || !a.enabled || a.status == 'DISABLED';
          }).toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      maxChildSize: 0.92,
      builder: (_, scroll) => ListView(
        controller: scroll,
        padding: EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: AppTheme.border, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          SizedBox(height: 14),
          Row(
            children: [
              Icon(Icons.event_note_rounded, color: AppTheme.primary),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      DateFormat('EEEE, MMM d, yyyy').format(widget.date),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      '${widget.pieces.length} item${widget.pieces.length == 1 ? '' : 's'} scheduled',
                      style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  showModalBottomSheet<bool>(
                    context: context,
                    useRootNavigator: true,
                    isScrollControlled: true,
                    useSafeArea: true,
                    backgroundColor: AppTheme.surface,
                    builder: (_) => AddContentPieceSheet(calendar: widget.calendar, initialDate: widget.date),
                  ).then((created) {
                    if (created == true) ref.invalidate(calendarDetailProvider(widget.calendar.id));
                  });
                },
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Add'),
              ),
            ],
          ),
          if (!isPastDate && dayActive.isNotEmpty && unautomatedPieces.isNotEmpty && templateAutomation != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.primary.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, size: 18, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${unautomatedPieces.length} new item(s) added on this automated date',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('daySheet.applyAutomation'),
                    onPressed: _applyingAutomation
                        ? null
                        : () => _applyAutomationToNewPieces(unautomatedPieces, templateAutomation),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    child: Text(_applyingAutomation ? 'Applying...' : 'Apply Automation'),
                  ),
                ],
              ),
            ),
          ],
          SizedBox(height: 16),
          for (final p in widget.pieces) ...[
            DayPieceCard(
              calendar: widget.calendar,
              piece: p,
              automation: automationByPieceId[p.id],
              autoOverview: autoOverview,
              onCreate2dForPiece: widget.onCreate2dForPiece,
            ),
            SizedBox(height: 10),
          ],
        ],
      ),
    );
  }
}

class DayPieceCard extends StatelessWidget {
  const DayPieceCard({
    super.key,
    required this.calendar,
    required this.piece,
    this.automation,
    this.autoOverview,
    this.onCreate2dForPiece,
  });
  final ContentCalendar calendar;
  final CalendarPiece piece;
  final VideoCalendarAutomation? automation;
  final CalendarAutomationOverview? autoOverview;
  final ValueChanged<CalendarPiece>? onCreate2dForPiece;

  @override
  Widget build(BuildContext context) {
    final brief = PieceBrief.parse(piece.videoScriptOrHooks);
    final hook = brief?.spokenHook ?? brief?.openingHook;
    final isCarousel = piece.contentType.toLowerCase().contains('carousel') ||
        brief?.format?.toLowerCase().contains('carousel') == true;
    final isVideo = !isCarousel &&
        (piece.contentType.toLowerCase().contains('reel') ||
            piece.contentType.toLowerCase().contains('video') ||
            piece.contentType.toLowerCase().contains('short'));

    return SectionCard(
      padding: const EdgeInsets.all(11),
      onTap: () {
        Navigator.pop(context);
        showModalBottomSheet<void>(
          context: context,
    useRootNavigator: true,
          isScrollControlled: true,
          backgroundColor: AppTheme.surface,
          builder: (_) => PieceSheet(calendar: calendar, piece: piece),
        );
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SingleChildScrollView(
          key: Key('dayPiece.tagsRow.${piece.id}'),
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            StatusChip(
              label: piece.contentType.isEmpty ? 'Post' : piece.contentType,
              color: isVideo ? AppTheme.accent : isCarousel ? AppTheme.success : AppTheme.accentBlue,
            ),
            if (!isCarousel && isVideo && brief != null && brief.timedBeats.isNotEmpty) ...[
              const SizedBox(width: 5),
              StatusChip(label: 'Script ${brief.spokenSeconds.toStringAsFixed(0)}s', color: AppTheme.accent),
            ],
            if (piece.postingTimeTz.isNotEmpty) ...[
              const SizedBox(width: 5),
              StatusChip(label: piece.postingTimeTz, color: AppTheme.textSecondary, icon: Icons.schedule_rounded),
            ],
            if (piece.platform.isNotEmpty) ...[
              const SizedBox(width: 5),
              StatusChip(label: piece.platform, color: AppTheme.accentBlue),
            ],
          ]),
        ),
        const SizedBox(height: 6),
        Text(
          piece.headline.isEmpty ? '(No headline)' : piece.headline,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        AuditMicroLine(
          padding: const EdgeInsets.only(top: 3),
          fontSize: 10,
          text: buildAuditSummary(
            createdAt: piece.createdAt,
            updatedAt: piece.updatedAt,
            createdVerb: 'Created',
            updatedVerb: 'Edited',
          ),
        ),
        if (automation != null && automation!.enabled && automation!.status != 'DISABLED') ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            decoration: BoxDecoration(
              color: (automation!.isSkipped || automation!.status == 'FAILED'
                      ? AppTheme.error
                      : automation!.isQuotaPaused
                          ? AppTheme.warning
                          : (automation!.isPosted || automation!.isScheduledPost)
                              ? AppTheme.success
                              : AppTheme.primary)
                  .withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: (automation!.isSkipped || automation!.status == 'FAILED'
                        ? AppTheme.error
                        : automation!.isQuotaPaused
                            ? AppTheme.warning
                            : (automation!.isPosted || automation!.isScheduledPost)
                                ? AppTheme.success
                                : AppTheme.primary)
                    .withValues(alpha: 0.45),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  automation!.isFailed ? Icons.error_outline_rounded : Icons.auto_awesome_rounded,
                  size: 16,
                  color: automation!.isSkipped || automation!.status == 'FAILED'
                      ? AppTheme.error
                      : automation!.isQuotaPaused
                          ? AppTheme.warning
                          : (automation!.isPosted || automation!.isScheduledPost)
                              ? AppTheme.success
                              : AppTheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'AI Auto Post: ${automation!.shortStatusLabel}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      if (automation!.isFailed && (automation!.lastError?.trim().isNotEmpty ?? false))
                        Text(
                          automation!.lastError!.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: AppTheme.error),
                        )
                      else if (automation!.targetPlatforms.isNotEmpty)
                        Text(
                          'Auto-post: ${automation!.targetPlatforms.map((e) => e.toUpperCase()).join(' · ')}',
                          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                        ),
                    ],
                  ),
                ),
                if (automation!.isFailed)
                  Consumer(
                    builder: (context, ref, _) {
                      final actionKey = 'retry:calauto:${automation!.id}';
                      final retrying = ref.watch(isActionInFlightProvider(actionKey));
                      return TextButton.icon(
                        key: Key('dayPiece.retry.${automation!.id}'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: AppTheme.error,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        ),
                        onPressed: retrying
                            ? null
                            : () async {
                                await ref.read(inFlightActionsProvider.notifier).runExclusive(actionKey, () async {
                                  try {
                                    await ref.read(videoAgentApiProvider).retryCalendarAutomation(automation!.id);
                                    ref.invalidate(videoAgentCalendarAutomationsProvider(calendar.id));
                                    ref.invalidate(calendarDetailProvider(calendar.id));
                                    if (context.mounted) {
                                      showSuccess(context, 'Retrying generation now.');
                                    }
                                  } catch (e) {
                                    if (context.mounted) {
                                      showError(context, 'Could not retry: ${errorText(e)}');
                                    }
                                  }
                                });
                              },
                        icon: retrying
                            ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.refresh_rounded, size: 14),
                        label: Text(retrying ? 'Retrying...' : 'Retry', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      );
                    },
                  )
                else
                  TextButton(
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                    onPressed: () {
                      CalendarAiAutomationSheet.show(
                        context,
                        calendarId: calendar.id,
                        pieces: [piece],
                        overview: autoOverview,
                      );
                    },
                    child: const Text('Edit', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
              ],
            ),
          ),
        ],
        if (hook?.isNotEmpty == true) ...[
          const SizedBox(height: 5),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppTheme.border.withValues(alpha: 0.5)),
            ),
            child: Row(
              children: [
                Icon(Icons.format_quote_rounded, size: 13, color: AppTheme.accent),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    hook!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, fontStyle: FontStyle.italic, color: AppTheme.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              minimumSize: const Size(0, 36),
            ),
            onPressed: () {
              Navigator.pop(context);
              showModalBottomSheet<void>(
                context: context,
                useRootNavigator: true,
                isScrollControlled: true,
                backgroundColor: AppTheme.surface,
                builder: (_) => PieceSheet(calendar: calendar, piece: piece),
              );
            },
            icon: const Icon(Icons.description_rounded, size: 14),
            label: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'Brief',
                maxLines: 1,
                softWrap: false,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
        if (!isCarousel && isVideo) ...[
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                  minimumSize: const Size(0, 36),
                  backgroundColor: AppTheme.accent,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  Navigator.pop(context);
                  context.push('/camera', extra: {
                    'hook': hook ?? piece.headline,
                    'script': brief?.teleprompterText ?? piece.videoScriptOrHooks,
                    'projectId': calendar.projectId,
                    'pieceId': piece.id,
                  });
                },
                icon: const Icon(Icons.videocam_rounded, size: 15),
                label: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Shoot',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                  minimumSize: const Size(0, 36),
                  backgroundColor: AppTheme.primary.withValues(alpha: 0.16),
                  foregroundColor: AppTheme.primary,
                ),
                onPressed: () {
                  Navigator.pop(context);
                  onCreate2dForPiece?.call(piece);
                },
                icon: Icon(
                  (piece.finalVideoUrl?.trim().isNotEmpty == true ||
                          (automation?.renderJobId?.trim().isNotEmpty == true && !(automation?.isFailed ?? false)))
                      ? Icons.smart_display_rounded
                      : Icons.auto_awesome_motion_rounded,
                  size: 16,
                ),
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    (piece.finalVideoUrl?.trim().isNotEmpty == true ||
                            (automation?.renderJobId?.trim().isNotEmpty == true && !(automation?.isFailed ?? false)))
                        ? 'Watch / Edit Video'
                        : 'Create with AI Studio',
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          ]),
        ],
      ]),
    );
  }
}

class _AiCalendarToolbar extends StatelessWidget {
  const _AiCalendarToolbar({
    required this.multiSelectMode,
    required this.selectedPieces,
    required this.allPieces,
    required this.automations,
    required this.onToggleSelectMode,
    required this.onToggleSelectAll,
    required this.onConfigureAutomation,
    required this.onDeleteSelected,
    required this.onInspectDateMore,
    this.onOpenOverview,
  });

  final bool multiSelectMode;
  final List<CalendarPiece> selectedPieces;
  final List<CalendarPiece> allPieces;
  final List<VideoCalendarAutomation> automations;
  final VoidCallback onToggleSelectMode;
  final VoidCallback onToggleSelectAll;
  final VoidCallback onConfigureAutomation;
  final VoidCallback onDeleteSelected;
  final void Function(DateTime date, List<CalendarPiece> pieces) onInspectDateMore;
  final VoidCallback? onOpenOverview;

  @override
  Widget build(BuildContext context) {
    final active = automations.where((a) => a.enabled && a.status != 'DISABLED').toList();
    final postedCount = active.where((a) => a.isPosted).length;

    final byDate = <DateTime, List<CalendarPiece>>{};
    for (final p in allPieces) {
      if (p.dateScheduled == null) continue;
      final d = DateTime(p.dateScheduled!.year, p.dateScheduled!.month, p.dateScheduled!.day);
      byDate.putIfAbsent(d, () => []).add(p);
    }
    final selectedDates = selectedPieces
        .map((p) => p.dateScheduled)
        .whereType<DateTime>()
        .map((d) => DateTime(d.year, d.month, d.day))
        .toSet()
        .toList()
      ..sort();

    final isNonConsecutive = selectedDates.length > 1 &&
        selectedDates.last.difference(selectedDates.first).inDays + 1 != selectedDates.length;
    final dateSummaryLine = selectedDates.isEmpty
        ? 'Tap dates on the calendar below to select items'
        : isNonConsecutive
            ? 'Start: ${DateFormat('MMM d').format(selectedDates.first)} · End: ${DateFormat('MMM d').format(selectedDates.last)} (${selectedDates.length} non-consecutive dates, ${selectedPieces.length} items)'
            : 'Start: ${DateFormat('MMM d').format(selectedDates.first)} · End: ${DateFormat('MMM d').format(selectedDates.last)} (${selectedDates.length} dates, ${selectedPieces.length} items)';

    return SectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: AppTheme.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.auto_awesome_rounded, color: AppTheme.accent, size: 17),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'AI Auto Post',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      multiSelectMode
                          ? dateSummaryLine
                          : active.isEmpty
                              ? 'Pick dates to automate creation & publishing'
                              : '${active.length} automated · $postedCount posted',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppTheme.textSecondary, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (!multiSelectMode)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (active.isNotEmpty && onOpenOverview != null)
                  OutlinedButton.icon(
                    onPressed: onOpenOverview,
                    icon: const Icon(Icons.insights_rounded, size: 15),
                    label: const Text('Overview', style: TextStyle(fontSize: 12)),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    ),
                  ),
                ElevatedButton.icon(
                  onPressed: onToggleSelectMode,
                  icon: const Icon(Icons.date_range_rounded, size: 15),
                  label: const Text('Select Dates', style: TextStyle(fontSize: 12)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  ),
                ),
              ],
            )
          else ...[
            if (selectedDates.isNotEmpty) ...[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final d in selectedDates)
                    () {
                      final dayPieces = byDate[d] ?? const <CalendarPiece>[];
                      final checkedOnDay = dayPieces.where((p) => selectedPieces.any((s) => s.id == p.id)).length;
                      return ActionChip(
                        avatar: const Icon(Icons.tune_rounded, size: 14),
                        label: Text(
                          '${DateFormat('MMM d').format(d)} ($checkedOnDay/${dayPieces.length})',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        onPressed: () => onInspectDateMore(d, dayPieces),
                      );
                    }(),
                ],
              ),
              const SizedBox(height: 8),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ActionChip(
                  avatar: Icon(
                    selectedPieces.length == allPieces.length ? Icons.deselect_rounded : Icons.select_all_rounded,
                    size: 16,
                  ),
                  label: Text(selectedPieces.length == allPieces.length ? 'Clear All' : 'Select All (${allPieces.length})'),
                  onPressed: onToggleSelectAll,
                ),
                if (selectedPieces.isNotEmpty) ...[
                  ElevatedButton.icon(
                    onPressed: onConfigureAutomation,
                    icon: const Icon(Icons.schedule_send_rounded, size: 16),
                    label: Text('Set Automation (${selectedPieces.length})'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const Key('calendar.deleteSelectedBtn'),
                    onPressed: onDeleteSelected,
                    icon: Icon(Icons.delete_outline_rounded, size: 16, color: AppTheme.error),
                    label: Text('Delete (${selectedPieces.length})', style: TextStyle(color: AppTheme.error)),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: AppTheme.error.withValues(alpha: 0.45)),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    ),
                  ),
                ],
                TextButton(
                  onPressed: onToggleSelectMode,
                  child: const Text('Done'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class PieceSheet extends ConsumerStatefulWidget {
  const PieceSheet({super.key, required this.calendar, required this.piece});
  final ContentCalendar calendar;
  final CalendarPiece piece;

  @override
  ConsumerState<PieceSheet> createState() => _PieceSheetState();
}

class _PieceSheetState extends ConsumerState<PieceSheet> {
  late PieceStatus _status = widget.piece.status;
  late CalendarPiece _currentPiece = widget.piece;
  bool _isEditing = false;
  bool _saving = false;
  bool _regenerating = false;
  bool _deleting = false;
  Map<String, String>? _prevPieceBackup;

  late final _headline = TextEditingController(text: _currentPiece.headline);
  late final _adCopy = TextEditingController(text: _currentPiece.adCopyFull);
  late final _script = TextEditingController(text: _currentPiece.videoScriptOrHooks);
  late final _cta = TextEditingController(text: _currentPiece.callToAction);
  late final _hashtags = TextEditingController(text: _currentPiece.hashtags.join(' '));
  late final _visualBrief = TextEditingController(text: _currentPiece.visualAssetsBrief);

  /// Autopilot pieces store a structured brief (JSON) in `videoScriptOrHooks`; older ones are plain text.
  PieceBrief? get _brief => PieceBrief.parse(_script.text);
  String? get _hookLine => _brief?.openingHook ?? _script.text.split('\n').firstOrNull;
  String get _prompterScript {
    final b = _brief;
    if (b == null) return _script.text;
    return b.hasScript ? b.teleprompterText : '';
  }

  bool get _isVideoPiece {
    if (_isCarousel) return false;
    final t = _currentPiece.contentType.toLowerCase();
    return t.contains('video') || t.contains('reel') || t.contains('short');
  }

  bool get _isCarousel =>
      _currentPiece.contentType.toLowerCase().contains('carousel') || _brief?.format?.toLowerCase().contains('carousel') == true;

  List<Widget> _briefBlocks(PieceBrief b) => [
        _block('Hook (say this)', b.spokenHook ?? b.hook ?? ''),
        _block('On-screen hook', b.onScreenHook ?? ''),
        _block('Script Beats${b.durationSec == null ? '' : ' · ~${b.durationSec}s'}',
            [for (var i = 0; i < b.body.length; i++) '${i + 1}. ${b.body[i].beat}'].join('\n')),
        _block('Loop back', b.retentionLoop ?? ''),
        _block('Spoken CTA', b.cta ?? ''),
        _block('Shot notes', b.shotNotes.map((n) => '• $n').join('\n')),
        _block('Visual idea', b.visualBrief ?? ''),
      ];

  @override
  void dispose() {
    _headline.dispose();
    _adCopy.dispose();
    _script.dispose();
    _cta.dispose();
    _hashtags.dispose();
    _visualBrief.dispose();
    super.dispose();
  }

  Future<void> _saveChanges() async {
    setState(() => _saving = true);
    final tags = _hashtags.text
        .split(RegExp(r'[\s,]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .map((s) => s.startsWith('#') ? s : '#$s')
        .toList();

    final outcome = await guarded(
      context,
      () => ref.read(socialApiProvider).updatePiece(widget.calendar.id, _currentPiece.id, {
        'headline': _headline.text.trim(),
        'adCopyFull': _adCopy.text.trim(),
        'videoScriptOrHooks': _script.text.trim(),
        'callToAction': _cta.text.trim(),
        'hashtags': tags,
        'visualAssetsBrief': _visualBrief.text.trim(),
      }),
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (outcome != null) _isEditing = false;
    });
    if (outcome != null) {
      showSuccess(context, 'Piece updated');
      ref.invalidate(calendarDetailProvider(widget.calendar.id));
    }
  }

  Future<void> _deletePiece() async {
    if (_deleting) return;
    final p = _currentPiece;
    final title = p.headline.trim().isEmpty ? 'this item' : '"${p.headline.trim()}"';
    final confirmed = await confirm(
      context,
      title: 'Delete from calendar?',
      message: 'Remove $title from the content calendar? This cannot be undone.',
      action: 'Delete',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    await ref.read(inFlightActionsProvider.notifier).runExclusive(
      'calendar_piece:delete:${p.id}',
      () async {
        if (mounted) setState(() => _deleting = true);
        try {
          await ref.read(socialApiProvider).deletePiece(widget.calendar.id, p.id);
          ref.invalidate(calendarDetailProvider(widget.calendar.id));
          ref.invalidate(calendarsProvider);
          ref.invalidate(videoAgentCalendarAutomationsProvider(widget.calendar.id));
          if (!mounted) return;
          Navigator.pop(context);
          showSuccess(context, 'Deleted from calendar');
        } catch (e) {
          if (mounted) {
            setState(() => _deleting = false);
            showError(context, e);
          } else {
            showGlobalError('Could not delete piece: ${errorText(e)}');
          }
        }
      },
    );
  }

  Future<void> _regenerateWithAi() async {
    final projectId = widget.calendar.projectId ?? ref.read(activeProjectProvider).valueOrNull?.id;
    if (projectId == null) {
      showError(context, 'Project context is required for AI regeneration.');
      return;
    }

    final instruction = await promptText(
      context,
      title: 'AI Autopilot Rewrite',
      label: 'Specific guidance (optional)',
      action: 'Rewrite Piece',
    );
    if (!mounted) return;

    setState(() => _regenerating = true);
    final rewritten = await guarded(
      context,
      () => ref.read(socialApiProvider).regeneratePiece(
            projectId,
            _currentPiece.id,
            instruction: instruction?.trim().isEmpty ?? true ? null : instruction!.trim(),
          ),
    );
    if (!mounted) return;
    setState(() => _regenerating = false);
    if (rewritten != null) {
      setState(() {
        _currentPiece = rewritten;
        _headline.text = rewritten.headline;
        _adCopy.text = rewritten.adCopyFull;
        _script.text = rewritten.videoScriptOrHooks;
        _cta.text = rewritten.callToAction;
        _hashtags.text = rewritten.hashtags.join(' ');
        _visualBrief.text = rewritten.visualAssetsBrief;
      });
      showSuccess(context, 'Piece rewritten by AI Autopilot!');
      ref.invalidate(calendarDetailProvider(widget.calendar.id));
    }
  }

  Widget _block(String label, String text) => text.trim().isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(label.toUpperCase(), style: Theme.of(context).textTheme.labelSmall)),
              IconButton(
                tooltip: 'Copy',
                icon: const Icon(Icons.copy_rounded, size: 16),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: text));
                  if (mounted) showInfo(context, '$label copied');
                },
              ),
            ]),
            SelectableText(text),
          ]),
        );

  Widget _buildAiCommandBar(String? projectId, String hintText) => AiCommandEditBar(
        projectId: projectId,
        contentType: 'calendar_piece',
        hintText: hintText,
        getCurrentContent: () => {
          'headline': _headline.text,
          'adCopyFull': _adCopy.text,
          'videoScriptOrHooks': _script.text,
          'callToAction': _cta.text,
          'hashtags': _hashtags.text.split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList(),
          'visualAssetsBrief': _visualBrief.text,
        },
        canUndo: _prevPieceBackup != null,
        onUndo: () {
          final prev = _prevPieceBackup;
          if (prev != null) {
            setState(() {
              _headline.text = prev['headline'] ?? '';
              _adCopy.text = prev['adCopyFull'] ?? '';
              _script.text = prev['videoScriptOrHooks'] ?? '';
              _cta.text = prev['callToAction'] ?? '';
              _hashtags.text = prev['hashtags'] ?? '';
              _visualBrief.text = prev['visualAssetsBrief'] ?? '';
              _prevPieceBackup = null;
            });
          }
        },
        onTransformed: (updated, _) async {
          _prevPieceBackup = {
            'headline': _headline.text,
            'adCopyFull': _adCopy.text,
            'videoScriptOrHooks': _script.text,
            'callToAction': _cta.text,
            'hashtags': _hashtags.text,
            'visualAssetsBrief': _visualBrief.text,
          };
          setState(() {
            if (updated['headline'] != null) _headline.text = updated['headline'].toString();
            if (updated['adCopyFull'] != null) _adCopy.text = updated['adCopyFull'].toString();
            if (updated['videoScriptOrHooks'] != null) _script.text = updated['videoScriptOrHooks'].toString();
            if (updated['callToAction'] != null) _cta.text = updated['callToAction'].toString();
            if (updated['visualAssetsBrief'] != null) _visualBrief.text = updated['visualAssetsBrief'].toString();
            if (updated['hashtags'] is List) _hashtags.text = (updated['hashtags'] as List).join(' ');
            _isEditing = true;
          });
        },
      );

  @override
  Widget build(BuildContext context) {
    final p = _currentPiece;
    final b = _brief;
    final projectId = widget.calendar.projectId ?? ref.watch(activeProjectProvider).valueOrNull?.id;
    final isTextPost = !_isCarousel && !_isVideoPiece;
    final pieceClipList = _isVideoPiece
        ? pieceClips(ref.watch(vaultItemsProvider).valueOrNull ?? const <VaultItem>[], p.id)
        : const <VaultItem>[];

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.88,
      maxChildSize: 0.96,
      builder: (_, scroll) => ListView(controller: scroll, padding: EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
        Row(
          children: [
            Expanded(
              child: Text(
                p.headline.isEmpty ? '(No headline)' : p.headline,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(
              tooltip: _isEditing ? 'Cancel editing' : 'Edit piece',
              icon: Icon(_isEditing ? Icons.close_rounded : Icons.edit_rounded, color: AppTheme.primary),
              onPressed: _deleting ? null : () => setState(() => _isEditing = !_isEditing),
            ),
            IconButton(
              key: const Key('pieceSheet.deleteBtn'),
              tooltip: 'Delete piece',
              icon: _deleting
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.error),
                    )
                  : Icon(Icons.delete_outline_rounded, color: AppTheme.error),
              onPressed: _deleting ? null : _deletePiece,
            ),
          ],
        ),
        SizedBox(height: 8),
        SingleChildScrollView(
          key: const Key('pieceSheet.tagsRow'),
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            if (p.platform.isNotEmpty) ...[
              StatusChip(label: p.platform, color: AppTheme.accentBlue),
              const SizedBox(width: 6),
            ],
            if (p.contentType.isNotEmpty) ...[
              StatusChip(
                label: p.contentType,
                color: _isCarousel ? AppTheme.success : _isVideoPiece ? AppTheme.accent : AppTheme.accentBlue,
              ),
              const SizedBox(width: 6),
            ],
            if (p.pillar.isNotEmpty) ...[
              StatusChip(label: p.pillar, color: AppTheme.textSecondary),
              const SizedBox(width: 6),
            ],
            StatusChip(label: fmtDate(p.dateScheduled), color: AppTheme.textSecondary, icon: Icons.event_rounded),
            if (p.postingTimeTz.isNotEmpty) ...[
              const SizedBox(width: 6),
              StatusChip(label: p.postingTimeTz, color: AppTheme.textSecondary, icon: Icons.schedule_rounded),
            ],
            if (p.estimatedImpressions != null) ...[
              const SizedBox(width: 6),
              StatusChip(label: '~${p.estimatedImpressions} impressions', color: AppTheme.textSecondary),
            ],
            if (p.mood != null) ...[
              const SizedBox(width: 6),
              StatusChip(label: p.mood!.replaceAll('_', ' '), color: AppTheme.accentBlue, icon: Icons.mood_rounded),
            ],
          ]),
        ),
        AuditMicroLine(
          padding: const EdgeInsets.only(top: 8),
          fontSize: 10,
          text: buildAuditSummary(
            createdAt: p.createdAt,
            updatedAt: p.updatedAt,
            createdVerb: 'Created',
            updatedVerb: 'Edited',
          ),
        ),
        SizedBox(height: 12),
        if (p.criticSkipped) ...[
          Container(
            padding: EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.warning.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.warning.withValues(alpha: 0.4)),
            ),
            child: Row(children: [
              Icon(Icons.rule_rounded, color: AppTheme.warning, size: 18),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'The AI quality review could not run for this piece. Brand words and platform limits were still enforced; read it once before posting.',
                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
              ),
            ]),
          ),
          SizedBox(height: 12),
        ],
        if (p.trend != null) ...[
          TrendEvidenceCard(trend: p.trend!, initiallyExpanded: false),
          SizedBox(height: 12),
        ],

        if (_isVideoPiece && pieceClipList.isNotEmpty) ...[
          PieceClipsSection(
            piece: p,
            status: _status,
            projectId: projectId,
            hook: _hookLine ?? p.headline,
            script: _prompterScript,
            onStatusChanged: (s) => setState(() => _status = s),
          ),
          const SizedBox(height: 12),
        ],

        // Edit mode vs Piece-Type Specific Read Views
        if (_isEditing) ...[
          SizedBox(height: 8),
          TextField(controller: _headline, decoration: fieldDecoration(isTextPost ? 'Title' : 'Headline')),
          if (!_isCarousel && !isTextPost) ...[
            SizedBox(height: 12),
            if (_brief == null)
              TextField(controller: _script, minLines: 2, maxLines: 6, decoration: fieldDecoration('Script / Hooks'))
            else
              Text('The hook and script were written by Autopilot. Use "AI Autopilot Rewrite" with an instruction to change them.'),
          ],
          SizedBox(height: 12),
          TextField(
            controller: _adCopy,
            minLines: 4,
            maxLines: 10,
            decoration: fieldDecoration(isTextPost ? 'Post Content' : 'Full Caption / Ad Copy'),
          ),
          if (!isTextPost && !_isCarousel) ...[
            SizedBox(height: 12),
            TextField(controller: _cta, decoration: fieldDecoration('Call to Action')),
            SizedBox(height: 12),
            TextField(controller: _hashtags, decoration: fieldDecoration('Hashtags')),
            SizedBox(height: 12),
            TextField(controller: _visualBrief, minLines: 2, maxLines: 4, decoration: fieldDecoration('Visual Brief')),
          ],
          SizedBox(height: 16),
          ElevatedButton(
            onPressed: _saving ? null : _saveChanges,
            child: _saving
                ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Text('Save Changes'),
          ),
        ] else if (_isCarousel) ...[
          if (b?.carouselSlides.isNotEmpty == true) ...[
            Row(children: [
              Icon(Icons.slideshow_rounded, size: 18, color: AppTheme.success),
              SizedBox(width: 8),
              Text(
                'CAROUSEL SLIDES',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.1, color: AppTheme.success),
              ),
            ]),
            SizedBox(height: 8),
            for (var i = 0; i < b!.carouselSlides.length; i++) ...[
              Container(
                margin: EdgeInsets.only(bottom: 8),
                padding: EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.border.withValues(alpha: 0.4)),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.success.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      'Slide ${i + 1}${b.carouselSlides[i].role == null ? '' : ' · ${b.carouselSlides[i].role}'}',
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: AppTheme.success),
                    ),
                  ),
                  SizedBox(height: 6),
                  Text(b.carouselSlides[i].headline, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  if (b.carouselSlides[i].body?.isNotEmpty == true) ...[
                    SizedBox(height: 4),
                    SelectableText(
                      b.carouselSlides[i].body!,
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ],
                ]),
              ),
            ],
          ],
          _block('Caption', _adCopy.text),
          const SizedBox(height: 14),
          Row(children: [
            if (projectId != null) ...[
              Expanded(
                child: FilledButton.tonalIcon(
                  key: const Key('pieceSheet.designCarouselBtn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.success.withValues(alpha: 0.15),
                    foregroundColor: AppTheme.success,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                  ),
                  onPressed: () {
                    final hostCtx = Navigator.of(context, rootNavigator: true).context;
                    final seedCopy = [
                      if (p.headline.trim().isNotEmpty) p.headline.trim(),
                      if (p.adCopyFull.trim().isNotEmpty) p.adCopyFull.trim(),
                      if (p.visualAssetsBrief.trim().isNotEmpty) p.visualAssetsBrief.trim(),
                    ].join('\n\n');
                    final isScript = RegExp(r'^Slide\s+\d+:', multiLine: true).hasMatch(seedCopy);
                    Navigator.pop(context);
                    showCarouselSheet(
                      hostCtx,
                      projectId: projectId,
                      pieceId: p.id,
                      title: p.headline,
                      initialPrompt: seedCopy.isNotEmpty ? seedCopy : p.headline,
                      initialMode: isScript ? 'script' : 'topic',
                    );
                  },
                  icon: const Icon(Icons.view_carousel_rounded, size: 17),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Design Carousel', maxLines: 1, softWrap: false),
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: FilledButton.tonalIcon(
                key: const Key('pieceSheet.aiRewriteBtn'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                ),
                onPressed: _regenerating ? null : _regenerateWithAi,
                icon: _regenerating
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(Icons.auto_awesome_rounded, size: 16, color: AppTheme.primary),
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(_regenerating ? 'Rewriting…' : 'AI Rewrite', maxLines: 1, softWrap: false),
                ),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          _buildAiCommandBar(projectId, 'Ask AI: "Turn into Tenglish", "Translate to Hindi", "Punchier"...'),
        ] else if (isTextPost) ...[
          _block('Title', _headline.text),
          _block('Content', _adCopy.text.isNotEmpty ? _adCopy.text : _script.text),
          const SizedBox(height: 14),
          Row(children: [
            if (projectId != null) ...[
              Expanded(
                child: FilledButton.icon(
                  key: const Key('pieceSheet.createTextPostBtn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                  ),
                  onPressed: () {
                    final router = GoRouter.maybeOf(context);
                    final tags = _hashtags.text.trim();
                    final bodyText = _adCopy.text.trim().isNotEmpty ? _adCopy.text.trim() : _script.text.trim();
                    final fullContent = tags.isNotEmpty && !bodyText.contains(tags)
                        ? '$bodyText\n\n$tags'
                        : bodyText;
                    Navigator.pop(context);
                    router?.push(
                      '/posts/new?projectId=$projectId&calendarId=${widget.calendar.id}&pieceId=${p.id}',
                      extra: {
                        'title': _headline.text.trim(),
                        'content': fullContent,
                        'mediaType': 'text',
                      },
                    );
                  },
                  icon: const Icon(Icons.send_rounded, size: 17),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Create Post', maxLines: 1, softWrap: false),
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: FilledButton.tonalIcon(
                key: const Key('pieceSheet.aiRewriteBtn'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                ),
                onPressed: _regenerating ? null : _regenerateWithAi,
                icon: _regenerating
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(Icons.auto_awesome_rounded, size: 16, color: AppTheme.primary),
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(_regenerating ? 'Rewriting…' : 'AI Rewrite', maxLines: 1, softWrap: false),
                ),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          _buildAiCommandBar(projectId, 'Ask AI: "Turn into Tenglish", "Translate to Hindi", "More engaging"...'),
        ] else ...[
          // Reel / Video Piece
          Row(children: [
            if (_prompterScript.trim().isNotEmpty || b?.hasScript == true) ...[
              Expanded(
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary.withValues(alpha: 0.15),
                    foregroundColor: AppTheme.primary,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                  ),
                  onPressed: () {
                    Navigator.pop(context);
                    context.push(
                      '/planner/script?calendarId=${widget.calendar.id}&pieceId=${p.id}',
                      extra: {
                        'piece': p,
                        'calendar': widget.calendar,
                      },
                    );
                  },
                  icon: const Icon(Icons.menu_book_rounded, size: 17),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('View detailed script', maxLines: 1, softWrap: false),
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: FilledButton.tonalIcon(
                key: const Key('pieceSheet.aiRewriteBtn'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                ),
                onPressed: _regenerating ? null : _regenerateWithAi,
                icon: _regenerating
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(Icons.auto_awesome_rounded, size: 16, color: AppTheme.primary),
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(_regenerating ? 'Rewriting…' : 'AI Rewrite', maxLines: 1, softWrap: false),
                ),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          _buildAiCommandBar(projectId, 'Ask AI: "Turn into Tenglish", "Hindi native", "Better hook"...'),
          if (b case final br?) ..._briefBlocks(br) else _block('Script / hooks', _script.text),
          _block('Caption', _adCopy.text),
          _block('Call to action', _cta.text),
          _block('Hashtags', _hashtags.text),
          _block('Visual brief', _visualBrief.text),
          _block('Notes', p.notes),
        ],
      ]),
    );
  }
}

/// Why a piece is timely: the trend it covers, the code-computed signal, what the audience asks, and the sources.
class TrendEvidenceCard extends StatefulWidget {
  const TrendEvidenceCard({super.key, required this.trend, this.initiallyExpanded = false});
  final PieceTrendInfo trend;
  final bool initiallyExpanded;

  @override
  State<TrendEvidenceCard> createState() => _TrendEvidenceCardState();
}

class _TrendEvidenceCardState extends State<TrendEvidenceCard> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final trend = widget.trend;
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: const Key('pieceSheet.whyTimelyToggle'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Icon(Icons.local_fire_department_rounded, color: AppTheme.accent, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'WHY THIS IS TIMELY',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.1, color: AppTheme.accent),
                        ),
                        if (!_expanded && trend.title.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            trend.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(
                    _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                    size: 20,
                    color: AppTheme.accent,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(trend.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  if (trend.whyNow.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(trend.whyNow, style: TextStyle(fontSize: 13, color: AppTheme.textSecondary)),
                  ],
                  if (trend.signal != null) ...[
                    const SizedBox(height: 8),
                    StatusChip(label: trend.signal!, color: AppTheme.accent, icon: Icons.insights_rounded),
                  ],
                  if (trend.audienceQuestions.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text('What people are asking', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
                    const SizedBox(height: 4),
                    for (final q in trend.audienceQuestions.take(3))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text('• $q', style: const TextStyle(fontSize: 13)),
                      ),
                  ],
                  if (trend.sourceUrls.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text('Sources', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
                    for (final url in trend.sourceUrls.take(3))
                      InkWell(
                        onTap: () {
                          final uri = Uri.tryParse(url);
                          if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
                            launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Text(
                            Uri.tryParse(url)?.host.replaceFirst('www.', '') ?? url,
                            style: TextStyle(fontSize: 12, color: AppTheme.accentBlue, decoration: TextDecoration.underline),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class AddContentPieceSheet extends ConsumerStatefulWidget {
  const AddContentPieceSheet({super.key, required this.calendar, required this.initialDate});
  final ContentCalendar calendar;
  final DateTime initialDate;

  @override
  ConsumerState<AddContentPieceSheet> createState() => _AddContentPieceSheetState();
}

class _AddContentPieceSheetState extends ConsumerState<AddContentPieceSheet> {
  String _contentType = 'Text Post';
  String _platform = 'LinkedIn';
  late DateTime _date = DateTime(widget.initialDate.year, widget.initialDate.month, widget.initialDate.day);
  final _headlineCtl = TextEditingController();
  final _copyCtl = TextEditingController();
  final _scriptCtl = TextEditingController();
  bool _saving = false;

  static const _types = ['Text Post', 'Carousel', 'Video'];

  List<String> _allowedPlatformsFor(List<SocialAccount> accounts) {
    final activePlats = accounts.where((a) => a.isActive).map((a) => a.platform).toSet();
    final labels = <String>[];
    if (activePlats.contains(SocialPlatform.linkedin)) labels.add('LinkedIn');
    if (activePlats.contains(SocialPlatform.facebook)) labels.add('Facebook');
    if (_contentType != 'Text Post' && activePlats.contains(SocialPlatform.instagram)) {
      labels.add('Instagram');
    }
    if (_contentType == 'Video' && activePlats.contains(SocialPlatform.youtube)) {
      labels.add('YouTube');
    }
    if (labels.length > 1) labels.add('Multi');
    if (labels.isEmpty) {
      return _contentType == 'Text Post'
          ? const ['LinkedIn', 'Facebook']
          : const ['Instagram', 'LinkedIn', 'Facebook'];
    }
    return labels;
  }

  @override
  void dispose() {
    _headlineCtl.dispose();
    _copyCtl.dispose();
    _scriptCtl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_headlineCtl.text.trim().isEmpty && _copyCtl.text.trim().isEmpty) {
      showError(context, 'Enter a headline or copy for this item.');
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(socialApiProvider).createPiece(widget.calendar.id, {
        'contentType': _contentType,
        'platform': _platform,
        'dateScheduled': _date.toIso8601String(),
        'headline': _headlineCtl.text.trim().isNotEmpty ? _headlineCtl.text.trim() : _copyCtl.text.trim().split('\n').first,
        'adCopyFull': _copyCtl.text.trim(),
        'videoScriptOrHooks': _scriptCtl.text.trim(),
      });
      if (mounted) {
        showSuccess(context, '$_contentType added to ${DateFormat('MMM d').format(_date)}');
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(activeProjectProvider).valueOrNull?.socialAccounts ?? const <SocialAccount>[];
    final platforms = _allowedPlatformsFor(accounts);
    if (!platforms.contains(_platform)) _platform = platforms.first;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppSheetGrabHandle(),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.add_circle_outline_rounded, color: AppTheme.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('Add Calendar Content', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SegmentedButton<String>(
              segments: [
                for (final t in _types) ButtonSegment(value: t, label: Text(t)),
              ],
              selected: {_contentType},
              onSelectionChanged: (s) => setState(() => _contentType = s.first),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _date,
                        firstDate: DateTime.now().subtract(const Duration(days: 7)),
                        lastDate: DateTime.now().add(const Duration(days: 365)),
                      );
                      if (picked != null && mounted) setState(() => _date = picked);
                    },
                    icon: const Icon(Icons.calendar_today_rounded, size: 16),
                    label: Text(DateFormat('MMM d, yyyy').format(_date)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _platform,
                    isExpanded: true,
                    decoration: fieldDecoration('Platform'),
                    items: platforms.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _platform = v);
                    },
                  ),
                ),
              ],
            ),
            if (_contentType == 'Text Post') ...[
              const SizedBox(height: 6),
              Text(
                'Instagram disabled for Text Posts (visual media required by Instagram API).',
                style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _headlineCtl,
              decoration: fieldDecoration(_contentType == 'Text Post' ? 'Post Title / Hook' : 'Headline'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _copyCtl,
              minLines: 3,
              maxLines: 6,
              decoration: fieldDecoration(_contentType == 'Text Post' ? 'Post Copy' : 'Caption / Brief'),
            ),
            if (_contentType == 'Video' || _contentType == 'Carousel') ...[
              const SizedBox(height: 10),
              TextField(
                controller: _scriptCtl,
                minLines: 2,
                maxLines: 5,
                decoration: fieldDecoration(_contentType == 'Video' ? 'Video Script / Notes' : 'Slide Talking Points'),
              ),
            ],
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _saving ? null : _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: _saving
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.check_rounded),
              label: Text(_saving ? 'Adding...' : 'Add $_contentType'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens AI 2D Studio prefilled with a calendar piece's script & brief.
Future<void> openCalendarPieceIn2dStudio(
  BuildContext context,
  WidgetRef ref,
  ContentCalendar calendar,
  CalendarPiece piece,
) async {
  // Enforce "Create once, Edit only unless deleted":
  // If a non-failed video already exists for this calendar piece, open it for Watch/Edit instead of creating a duplicate.
  List<VideoRenderJob> jobs = ref.read(videoRenderJobsProvider).valueOrNull ?? const <VideoRenderJob>[];
  var existingJob = jobs
      .where((j) => j.calendarPieceId == piece.id && !j.isFailed)
      .firstOrNull;
  if (existingJob == null && piece.finalVideoUrl?.trim().isNotEmpty == true) {
    try {
      jobs = await ref.read(videoAgentApiProvider).listJobs(projectId: calendar.projectId);
      existingJob = jobs.where((j) => j.calendarPieceId == piece.id && !j.isFailed).firstOrNull;
    } catch (_) {}
  }
  if (existingJob != null && context.mounted) {
    if (existingJob.isCompleted && (existingJob.outputVideoUrl?.isNotEmpty ?? false)) {
      await VideoRenderPlayerScreen.open(context, existingJob);
      return;
    }
    showInfo(context, 'Video for this piece is already building in AI Studio.');
    context.go('/studio');
    return;
  }

  final brief = PieceBrief.parse(piece.videoScriptOrHooks);
  final scriptSeed = (brief?.teleprompterText ?? '').trim().isNotEmpty
      ? brief!.teleprompterText.trim()
      : (piece.videoScriptOrHooks.trim().isNotEmpty
          ? piece.videoScriptOrHooks.trim()
          : piece.adCopyFull.trim());
  final visualNote = (brief?.visualBrief ?? piece.visualAssetsBrief).trim();
  final extraNotes = <String>[
    if (piece.headline.trim().isNotEmpty) 'Title/Topic: ${piece.headline.trim()}',
    if (visualNote.isNotEmpty) 'Visual Direction: $visualNote',
    if (piece.callToAction.trim().isNotEmpty) 'CTA: ${piece.callToAction.trim()}',
  ];
  final initialPrompt = [
    if (scriptSeed.isNotEmpty) scriptSeed,
    if (extraNotes.isNotEmpty) '\n---\n${extraNotes.join('\n')}',
  ].join('\n').trim();

  if (!context.mounted) return;
  await open2dAnimationFlow(
    context,
    ref,
    projectId: calendar.projectId,
    calendarPieceId: piece.id,
    initialInputMode: Create2dInputMode.script,
    initialPrompt: initialPrompt.isNotEmpty ? initialPrompt : piece.headline,
    initialDurationSec: brief?.durationSec,
  );
}

/// Opens the reusable AI Auto Post status & recovery overview bottom sheet.
Future<void> showCalendarAutomationOverviewSheet(
  BuildContext context,
  ContentCalendar c,
  CalendarAutomationOverview initialOverview,
) async {
  final pieceById = {for (final p in c.pieces) p.id: p};

  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surface,
    builder: (ctx) => Consumer(
      builder: (_, sheetRef, _) {
        final overview = sheetRef.watch(optimisticCalendarAutomationsProvider(c.id)).valueOrNull ?? initialOverview;
        final active = overview.automations.where((a) => a.enabled && a.status != 'DISABLED').toList();
        final dateSet = active
            .map((a) => a.scheduledPostAt)
            .whereType<DateTime>()
            .map((d) => DateTime(d.year, d.month, d.day))
            .toSet()
            .toList()
          ..sort();
        final platforms = active.expand((a) => a.targetPlatforms).toSet().toList()..sort();

        final completedCount = active.where((a) => a.generationStatus == 'Ready' || a.isScheduledPost || a.isPosted).length;
        final processingCount = active.where((a) => a.isRendering || a.generationStatus == 'Validating').length;
        final pendingCount = active.where((a) => a.status == 'SCHEDULED' || a.generationStatus == 'Pending' || a.generationStatus == 'Queued').length;
        final scheduledPostsCount = active.where((a) => a.publishingStatus == 'Scheduled' || a.isScheduledPost).length;
        final publishedCount = active.where((a) => a.isPosted || a.publishingStatus == 'Published').length;
        final attentionItems = active.where((a) => a.isFailed || a.isDelayed || a.publishingStatus == 'Needs Attention').toList();

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          maxChildSize: 0.92,
          builder: (_, scroll) => ListView(
            controller: scroll,
            padding: EdgeInsets.fromLTRB(18, 14, 18, MediaQuery.of(ctx).padding.bottom + 24),
            children: [
              const AppSheetGrabHandle(),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${c.displayName} · AI Auto Post', style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold)),
                        Text(
                          dateSet.isEmpty
                              ? '${active.length} items queued'
                              : '${DateFormat('MMM d').format(dateSet.first)} to ${DateFormat('MMM d').format(dateSet.last)} · ${dateSet.length} date(s)',
                          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (platforms.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final plat in platforms)
                      StatusChip(label: plat.toUpperCase(), color: AppTheme.accentBlue),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  StatusChip(label: 'Total: ${active.length}', color: AppTheme.textSecondary),
                  StatusChip(label: 'Ready: $completedCount', color: AppTheme.success),
                  StatusChip(label: 'Pending: $pendingCount', color: AppTheme.accentBlue),
                  StatusChip(label: 'Processing: $processingCount', color: AppTheme.primary),
                  StatusChip(label: 'Scheduled Posts: $scheduledPostsCount', color: AppTheme.accent),
                  StatusChip(label: 'Published: $publishedCount', color: AppTheme.success),
                  if (attentionItems.isNotEmpty)
                    StatusChip(label: 'Needs Attention: ${attentionItems.length}', color: AppTheme.warning),
                ],
              ),
              if (attentionItems.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Needs Attention (${attentionItems.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                const SizedBox(height: 8),
                for (final item in attentionItems)
                  Builder(
                    builder: (_) {
                      final actionKey = 'calendar_auto:action:${item.id}';
                      final busy = sheetRef.watch(isActionInFlightProvider(actionKey));
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.warning.withValues(alpha: 0.4)),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    pieceById[item.calendarPieceId]?.headline ?? item.contentLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                  ),
                                  Text(
                                    item.lastError?.isNotEmpty == true ? errorText(item.lastError!) : item.shortStatusLabel,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11.5, color: AppTheme.warning),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            TextButton(
                              onPressed: busy
                                  ? null
                                  : () async {
                                      await sheetRef.read(inFlightActionsProvider.notifier).runExclusive(
                                        actionKey,
                                        () async {
                                          final overlay = sheetRef.read(
                                            optimisticCalendarAutomationsOverlayProvider(c.id).notifier,
                                          );
                                          final isPublish = item.isReadyDelayedApproval;
                                          final nowUtc = DateTime.now().toUtc();
                                          final epoch = overlay.applyPatch(
                                            item.id,
                                            item.copyWith(
                                              status: isPublish ? 'POSTED' : 'PRODUCING',
                                              generationStatus: isPublish ? 'Ready' : 'Validating',
                                              publishingStatus: isPublish ? 'Published' : 'Scheduled',
                                              clearLastError: true,
                                              updatedAt: nowUtc,
                                            ),
                                          );
                                          try {
                                            final api = sheetRef.read(videoAgentApiProvider);
                                            if (isPublish) {
                                              await api.publishDelayedAutomation(item.id);
                                            } else {
                                              await api.triggerCalendarAutomationNow(item.id);
                                            }
                                            overlay.commitSuccess(item.id, epoch);
                                            sheetRef.invalidate(videoAgentCalendarAutomationsProvider(c.id));
                                          } catch (e) {
                                            overlay.rollback(item.id, epoch);
                                            showGlobalError(
                                              isPublish
                                                  ? 'Could not publish: ${errorText(e)}'
                                                  : 'Retry failed: ${errorText(e)}',
                                            );
                                          }
                                        },
                                      );
                                    },
                              child: Text(
                                busy
                                    ? 'Working...'
                                    : (item.isReadyDelayedApproval ? 'Publish Now' : 'Retry'),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
              ],
            ],
          ),
        );
      },
    ),
  );
}
