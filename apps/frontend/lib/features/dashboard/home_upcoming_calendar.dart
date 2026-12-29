import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/providers.dart';
import '../../core/state/optimistic_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/audit_timestamps.dart';
import '../../core/widgets/common.dart';
import '../../data/models/content_calendar.dart';
import '../../data/models/social_post.dart';
import '../../data/models/vault_item.dart';
import '../library/vault_provider.dart';
import '../planner/calendar_detail_screen.dart';
import '../planner/planner_providers.dart';
import '../posts/post_providers.dart';
import '../projects/project_provider.dart';
import '../video_agent/models/video_agent_models.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/calendar_ai_automation_sheet.dart';
import 'home_calendar_sheets.dart';
import 'studio_dashboard_screen.dart' show PostTile;

/// Posts closer together than this on one project compete for the same audience.
const cannibalizationWindow = Duration(minutes: 15);

/// Groups of posts scheduled within [cannibalizationWindow] of each other.
List<List<SocialPost>> findCannibalization(List<SocialPost> posts) {
  final dated = posts.where((p) => p.scheduledFor != null).toList()
    ..sort((a, b) => a.scheduledFor!.compareTo(b.scheduledFor!));
  final groups = <List<SocialPost>>[];
  var current = <SocialPost>[];
  for (final p in dated) {
    if (current.isNotEmpty && p.scheduledFor!.difference(current.last.scheduledFor!) < cannibalizationWindow) {
      current.add(p);
    } else {
      if (current.length > 1) groups.add(current);
      current = [p];
    }
  }
  if (current.length > 1) groups.add(current);
  return groups;
}

/// Unified Home Content Calendar: merges scheduled drops + AI content calendars
/// with enlarged split date boxes, smooth PageView swipe, and creative bottom sheets.
class HomeUpcomingCalendar extends ConsumerStatefulWidget {
  const HomeUpcomingCalendar({
    super.key,
    required this.projectId,
    required this.dashboardUpcoming,
    required this.spotlightBuilder,
  });

  final String projectId;
  final List<SocialPost> dashboardUpcoming;
  final Widget Function(SocialPost post) spotlightBuilder;

  @override
  ConsumerState<HomeUpcomingCalendar> createState() => _HomeUpcomingCalendarState();
}

class _HomeUpcomingCalendarState extends ConsumerState<HomeUpcomingCalendar> {
  static const int _initialPage = 1200;

  late final DateTime _anchorMonth = DateTime(DateTime.now().year, DateTime.now().month);
  late final PageController _pageController = PageController(initialPage: _initialPage);
  int _currentPage = _initialPage;
  DateTime? _selectedDay;
  bool _selectDatesMode = false;
  final Set<String> _selectedPieceIds = {};

  DateTime _monthForPage(int page) => DateTime(_anchorMonth.year, _anchorMonth.month + (page - _initialPage));

  DateTime get _month => _monthForPage(_currentPage);

  PostQuery _queryFor(DateTime month) => PostQuery(
        projectId: widget.projectId,
        from: month,
        to: DateTime(month.year, month.month + 1),
      );

  @override
  void didUpdateWidget(covariant HomeUpcomingCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.projectId != widget.projectId) {
      _selectedDay = null;
      _selectDatesMode = false;
      _selectedPieceIds.clear();
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _animateByDelta(int delta) {
    final next = _currentPage + delta;
    if (next < 0) return;
    _pageController.animateToPage(
      next,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  ContentCalendar? _resolveActiveCalendar(List<ContentCalendar> all) {
    final forProject = all.where((c) => c.projectId == widget.projectId).toList();
    if (forProject.isEmpty) return null;
    return forProject.where((c) => c.status == CalendarStatus.active).firstOrNull ?? forProject.first;
  }

  List<SocialPost> _mergeUpcoming(List<SocialPost> monthPosts) {
    final now = DateTime.now();
    final byId = <String, SocialPost>{};
    for (final p in widget.dashboardUpcoming) {
      final at = p.scheduledFor;
      if (at != null && !at.isBefore(now)) byId[p.id] = p;
    }
    for (final p in monthPosts) {
      final at = p.scheduledFor;
      if (at != null && !at.isBefore(now)) byId[p.id] = p;
    }
    final merged = byId.values.toList()
      ..sort((a, b) => a.scheduledFor!.compareTo(b.scheduledFor!));
    return merged.take(2).toList();
  }

  Future<void> _confirmAndDeletePost(BuildContext ctx, SocialPost post) async {
    final ok = await confirm(
      ctx,
      title: 'Delete post?',
      message: 'Remove "${post.displayTitle}"${post.status == PostStatus.scheduled ? ' and cancel its scheduled publish' : ''}?',
      action: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    try {
      await ref.read(socialApiProvider).deletePost(post.id);
      ref.invalidate(projectPostsProvider);
      ref.invalidate(projectDashboardProvider(widget.projectId));
      ref.invalidate(projectActivityProvider(widget.projectId));
      if (mounted) showSuccess(context, 'Post deleted');
    } catch (e) {
      if (mounted) showError(context, 'Could not delete post: ${errorText(e)}');
    }
  }

  Future<void> _deleteCalendar(ContentCalendar c) async {
    final ok = await confirm(
      context,
      title: 'Delete calendar?',
      message: 'All ${c.totalPieces} planned pieces in "${c.displayName}" will be removed.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await ref.read(inFlightActionsProvider.notifier).runExclusive(
      'calendar:delete:${c.id}',
      () async {
        ref.read(optimisticDeletedCalendarIdsProvider.notifier).update((s) => {...s, c.id});
        try {
          await ref.read(socialApiProvider).deleteCalendar(c.id);
          if (mounted) {
            setState(() {
              _selectDatesMode = false;
              _selectedPieceIds.clear();
            });
            showSuccess(context, 'Content calendar deleted');
          }
          ref.invalidate(calendarsProvider);
        } catch (e) {
          ref.read(optimisticDeletedCalendarIdsProvider.notifier).update((s) => {...s}..remove(c.id));
          showGlobalError('Could not delete calendar: ${errorText(e)}');
        }
      },
    );
  }

  Future<void> _deleteSelectedPieces(ContentCalendar c, Set<String> chosenIds) async {
    final ids = chosenIds.where((id) => c.pieces.any((p) => p.id == id)).toList();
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
            _selectDatesMode = false;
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

  Future<void> _openAiAutomationSheet(
    ContentCalendar c,
    CalendarAutomationOverview? overview,
    Set<String> chosenIds,
  ) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final autoByPiece = overview?.byPieceId ?? const <String, VideoCalendarAutomation>{};
    final selectedPieces = c.pieces.where((p) => chosenIds.contains(p.id)).toList();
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
        _selectDatesMode = false;
        _selectedPieceIds.clear();
      });
      ref.invalidate(videoAgentCalendarAutomationsProvider(c.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('AI Auto Post enabled for ${eligiblePieces.length} item(s).')),
      );
    }
  }

  Future<void> _openSelectionManagerSheet(
    ContentCalendar fullCal,
    CalendarAutomationOverview? overview,
  ) async {
    final result = await BulkCalendarSelectionSheet.show(
      context,
      calendar: fullCal,
      initialSelectedIds: _selectedPieceIds,
      automationByPieceId: overview?.byPieceId ?? const {},
      onSelectionChanged: (nextIds) {
        if (!mounted) return;
        setState(() {
          _selectedPieceIds
            ..clear()
            ..addAll(nextIds);
          if (_selectedPieceIds.isEmpty) {
            _selectDatesMode = false;
          }
        });
      },
    );
    if (!mounted || result == null) return;
    setState(() {
      _selectedPieceIds
        ..clear()
        ..addAll(result.selectedIds);
      if (_selectedPieceIds.isEmpty) {
        _selectDatesMode = false;
      }
    });
    if (result.action == BulkSelectionAction.automate) {
      await _openAiAutomationSheet(fullCal, overview, result.selectedIds);
    } else if (result.action == BulkSelectionAction.delete) {
      await _deleteSelectedPieces(fullCal, result.selectedIds);
    }
  }

  void _toggleDayPieces(List<CalendarPiece> piecesOnDay) {
    final ids = piecesOnDay.where((p) => p.id.isNotEmpty).map((p) => p.id).toList();
    if (ids.isEmpty) return;
    setState(() {
      final anySelected = ids.any(_selectedPieceIds.contains);
      if (anySelected) {
        _selectedPieceIds.removeAll(ids);
      } else {
        _selectedPieceIds.addAll(ids);
      }
      if (_selectedPieceIds.isEmpty) {
        _selectDatesMode = false;
      }
    });
  }

  ({int planned, int scheduled, int reels, int carousels, int textPosts}) _calendarStats(
    ContentCalendar? c,
    List<SocialPost> loadedPosts,
  ) {
    final planned = c == null ? 0 : (c.totalPieces > 0 ? c.totalPieces : c.pieces.length);
    final seenScheduled = <String>{};
    for (final p in [...widget.dashboardUpcoming, ...loadedPosts]) {
      if (p.status == PostStatus.scheduled) seenScheduled.add(p.id);
    }
    var reels = c?.reelsCount ?? 0;
    var carousels = c?.carouselsCount ?? 0;
    var textPosts = c?.postsCount ?? 0;
    if (c != null && (reels + carousels + textPosts) == 0 && c.pieces.isNotEmpty) {
      for (final p in c.pieces) {
        final ct = p.contentType.toLowerCase();
        if (ct.contains('carousel')) {
          carousels++;
        } else if (ct.contains('reel') || ct.contains('video') || ct.contains('short')) {
          reels++;
        } else {
          textPosts++;
        }
      }
    }
    return (
      planned: planned,
      scheduled: seenScheduled.length,
      reels: reels,
      carousels: carousels,
      textPosts: textPosts,
    );
  }

  Future<void> _openCalendarOptionsSheet(
    BuildContext context,
    ContentCalendar? activeCalendar,
    CalendarAutomationOverview? autoOverview,
    ({int planned, int scheduled, int reels, int carousels, int textPosts}) stats,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (sheetCtx) => SafeArea(
        top: false,
        child: Padding(
          key: const Key('homeCalendar.optionsSheet'),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: AppSheetGrabHandle()),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(Icons.calendar_month_rounded, color: AppTheme.primary, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Content Calendar',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                        if (activeCalendar != null)
                          AuditMicroLine(
                            showIcon: false,
                            padding: const EdgeInsets.only(top: 2),
                            fontSize: 10.5,
                            text: buildAuditSummary(
                              createdAt: activeCalendar.createdAt,
                              updatedAt: activeCalendar.updatedAt,
                              createdVerb: 'Created',
                              updatedVerb: 'Updated',
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (activeCalendar != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: Wrap(
                    spacing: 14,
                    runSpacing: 6,
                    children: [
                      Text(
                        'Plan: ${stats.planned}',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                      ),
                      Text(
                        'Scheduled: ${stats.scheduled}',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.primary),
                      ),
                      Text(
                        'Reels: ${stats.reels}',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.error),
                      ),
                      Text(
                        'Carousels: ${stats.carousels}',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.success),
                      ),
                      Text(
                        'Text Posts: ${stats.textPosts}',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 10),
              ListTile(
                key: const Key('homeCalendar.action.regenerate'),
                shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
                leading: Icon(Icons.auto_awesome_rounded, color: AppTheme.primary),
                title: Text(activeCalendar == null ? 'Generate calendar' : 'Regenerate calendar'),
                subtitle: Text(
                  activeCalendar == null
                      ? 'Create a multi-day AI content calendar'
                      : 'Replace current sprint with a fresh calendar',
                  style: const TextStyle(fontSize: 11.5),
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  context.push(
                    '/planner/new',
                    extra: activeCalendar != null ? {'replaceFrom': activeCalendar} : null,
                  );
                },
              ),
              if (activeCalendar != null)
                ListTile(
                  key: const Key('homeCalendar.action.extend'),
                  shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
                  leading: Icon(Icons.calendar_view_week_rounded, color: AppTheme.accent),
                  title: const Text('Extend calendar'),
                  subtitle: const Text('Generate more days after the last scheduled date', style: TextStyle(fontSize: 11.5)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    context.push('/planner/new', extra: activeCalendar);
                  },
                ),
              if (activeCalendar != null && autoOverview != null)
                ListTile(
                  key: const Key('homeCalendar.action.overview'),
                  shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
                  leading: Icon(Icons.bolt_rounded, color: AppTheme.success),
                  title: const Text('Automation overview'),
                  subtitle: const Text('Review active AI Auto Post runs & retries', style: TextStyle(fontSize: 11.5)),
                  onTap: () async {
                    Navigator.pop(sheetCtx);
                    await showCalendarAutomationOverviewSheet(context, activeCalendar, autoOverview);
                  },
                ),
              if (activeCalendar != null)
                ListTile(
                  key: const Key('homeCalendar.action.delete'),
                  shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
                  leading: Icon(Icons.delete_outline_rounded, color: AppTheme.error),
                  title: Text('Delete calendar', style: TextStyle(color: AppTheme.error)),
                  onTap: () async {
                    Navigator.pop(sheetCtx);
                    await _deleteCalendar(activeCalendar);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(vaultFoldersProvider);
    ref.watch(vaultItemsProvider);

    final calendarsAsync = ref.watch(calendarsProvider);
    final summaryCal = _resolveActiveCalendar(calendarsAsync.valueOrNull ?? const <ContentCalendar>[]);
    final detailAsync = summaryCal != null ? ref.watch(calendarDetailProvider(summaryCal.id)) : null;
    final activeCalendar = detailAsync?.valueOrNull ?? summaryCal;
    final autoOverview = activeCalendar != null
        ? ref.watch(optimisticCalendarAutomationsProvider(activeCalendar.id)).valueOrNull
        : null;
    final automationByPieceId = autoOverview?.byPieceId ?? const <String, VideoCalendarAutomation>{};

    final activeMonthQuery = _queryFor(_month);
    final prevMonthQuery = _queryFor(_monthForPage(_currentPage - 1));
    final nextMonthQuery = _queryFor(_monthForPage(_currentPage + 1));
    // Pre-warm adjacent months silently so horizontal swipe never pauses or flashes a spinner.
    ref.watch(projectPostsProvider(prevMonthQuery));
    ref.watch(projectPostsProvider(nextMonthQuery));
    final postsAsync = ref.watch(projectPostsProvider(activeMonthQuery));
    final loadedPosts = postsAsync.valueOrNull ?? const <SocialPost>[];
    final inMonth = loadedPosts
        .where((p) => p.scheduledFor != null && p.scheduledFor!.year == _month.year && p.scheduledFor!.month == _month.month)
        .toList()
      ..sort((a, b) => a.scheduledFor!.compareTo(b.scheduledFor!));
    final clashes = findCannibalization(inMonth);
    final upcoming = _mergeUpcoming(loadedPosts);
    final calStats = _calendarStats(activeCalendar, loadedPosts);

    final activeAutomations = (autoOverview?.automations ?? const <VideoCalendarAutomation>[])
        .where((a) => a.enabled && a.status != 'DISABLED')
        .toList();
    final postedAutoCount = activeAutomations.where((a) => a.isPosted).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Unified Header: Clean Icon + Content Calendar + Plan/Schedule counters + 3-dot sheet
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(Icons.calendar_month_rounded, color: AppTheme.primary, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Content Calendar',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                  color: AppTheme.textPrimary,
                                ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            'Plan ${calStats.planned} · Scheduled ${calStats.scheduled}',
                            key: const Key('homeCalendar.countsSummary'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const Key('homeCalendar.menu'),
                      icon: Icon(Icons.more_vert_rounded, color: AppTheme.textSecondary, size: 20),
                      tooltip: 'Calendar options',
                      onPressed: () => _openCalendarOptionsSheet(
                        context,
                        activeCalendar,
                        autoOverview,
                        calStats,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // 2. Compact AI Auto Post / Selection Strip (Zero page expansion)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: _buildAiAutoPostStrip(
                  context,
                  activeCalendar: activeCalendar,
                  autoOverview: autoOverview,
                  activeAutomationsCount: activeAutomations.length,
                  postedAutoCount: postedAutoCount,
                ),
              ),
              const SizedBox(height: 10),

              // 3. Smooth Swipe Month Header + PageView Grid
              Row(
                children: [
                  IconButton(
                    tooltip: 'Previous month',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.chevron_left_rounded),
                    onPressed: () => _animateByDelta(-1),
                  ),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: Text(
                        DateFormat('MMMM yyyy').format(_month),
                        key: ValueKey('${_month.year}-${_month.month}'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next month',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.chevron_right_rounded),
                    onPressed: () => _animateByDelta(1),
                  ),
                ],
              ),
              if (postsAsync.isLoading && postsAsync.valueOrNull == null)
                const Padding(
                  padding: EdgeInsets.only(bottom: 4),
                  child: ClipRRect(
                    borderRadius: BorderRadius.all(Radius.circular(99)),
                    child: LinearProgressIndicator(minHeight: 2),
                  ),
                ),
              if (postsAsync.hasError && postsAsync.valueOrNull == null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: ErrorView(
                    error: postsAsync.error!,
                    compact: true,
                    onRetry: () => ref.invalidate(projectPostsProvider(activeMonthQuery)),
                  ),
                ),
              if (loadedPosts.length >= 200)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: StatusChip(
                    label: 'Showing first 200 posts',
                    color: AppTheme.warning,
                    icon: Icons.warning_rounded,
                  ),
                ),
              _SwipeableMonthPager(
                controller: _pageController,
                initialPage: _initialPage,
                currentMonth: _month,
                monthForPage: _monthForPage,
                onPageChanged: (page) {
                  setState(() {
                    _currentPage = page;
                    _selectedDay = null;
                  });
                },
                pageBuilder: (pageMonth) {
                  final mPosts = ref.watch(projectPostsProvider(_queryFor(pageMonth))).valueOrNull ??
                      (pageMonth.year == _month.year && pageMonth.month == _month.month
                          ? loadedPosts
                          : const <SocialPost>[]);
                  final filteredPosts = mPosts
                      .where((p) =>
                          p.scheduledFor != null &&
                          p.scheduledFor!.year == pageMonth.year &&
                          p.scheduledFor!.month == pageMonth.month)
                      .toList();
                  return _SplitHomeMonthGrid(
                    month: pageMonth,
                    posts: filteredPosts,
                    calendarPieces: activeCalendar?.pieces ?? const <CalendarPiece>[],
                    automationByPieceId: automationByPieceId,
                    selectedDay: _selectedDay,
                    selectDatesMode: _selectDatesMode,
                    selectedPieceIds: _selectedPieceIds,
                    onTapDay: (date, dayPieces) {
                      if (_selectDatesMode) {
                        if (dayPieces.isEmpty) {
                          showInfo(context, 'No planned calendar items on ${fmtDate(date)}');
                        } else {
                          _toggleDayPieces(dayPieces);
                        }
                        return;
                      }
                      setState(() => _selectedDay = date);
                      _openUnifiedDaySheet(
                        context,
                        day: date,
                        inMonthPosts: filteredPosts,
                        activeCalendar: activeCalendar,
                      );
                    },
                    onLongPressDay: (date, dayPieces) {
                      if (dayPieces.isEmpty) {
                        showInfo(context, 'No planned calendar items on ${fmtDate(date)}');
                        return;
                      }
                      final ids = dayPieces.where((p) => p.id.isNotEmpty).map((p) => p.id).toList();
                      final allSelected = _selectDatesMode && ids.isNotEmpty && ids.every(_selectedPieceIds.contains);
                      if (allSelected) {
                        _toggleDayPieces(dayPieces);
                        return;
                      }
                      setState(() {
                        _selectDatesMode = true;
                        _selectedPieceIds.addAll(ids);
                      });
                    },
                  );
                },
              ),
              const SizedBox(height: 10),
              _buildLegendStrip(context),
              for (final g in clashes)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.warning.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppTheme.warning.withValues(alpha: 0.5)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.warning_amber_rounded, color: AppTheme.warning, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${g.length} posts within 15 minutes on ${fmtDateTime(g.first.scheduledFor)}: they will compete for reach.',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (upcoming.isEmpty)
          SectionCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(Icons.event_available_rounded, color: AppTheme.textMuted, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'No upcoming posts scheduled.',
                    style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                  ),
                ),
                TextButton(
                  onPressed: () => context.push('/posts/new?projectId=${widget.projectId}'),
                  child: const Text('Schedule post'),
                ),
              ],
            ),
          )
        else ...[
          widget.spotlightBuilder(upcoming.first),
          if (upcoming.length > 1) ...[
            const SizedBox(height: 6),
            for (final post in upcoming.skip(1).take(1))
              PostTile(
                post: post,
                onDelete: post.status == PostStatus.publishing
                    ? null
                    : () => _confirmAndDeletePost(context, post),
              ),
          ],
        ],
      ],
    );
  }

  Widget _buildAiAutoPostStrip(
    BuildContext context, {
    required ContentCalendar? activeCalendar,
    required CalendarAutomationOverview? autoOverview,
    required int activeAutomationsCount,
    required int postedAutoCount,
  }) {
    if (activeCalendar == null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: AppTheme.border),
        ),
        child: Row(
          children: [
            const Icon(Icons.auto_awesome_rounded, size: 17, color: kCalendarAiBlue),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Generate an AI Content Calendar to auto-plan scripts & posts.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () => context.push('/planner/new'),
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              ),
              child: const Text('Generate', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
    }

    if (activeCalendar.pieces.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: AppTheme.border),
        ),
        child: Row(
          children: [
            const Icon(Icons.auto_awesome_rounded, size: 17, color: kCalendarAiBlue),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'No planned items yet — tap any date to add.',
                style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
              ),
            ),
          ],
        ),
      );
    }

    if (_selectDatesMode) {
      final selectedCount = activeCalendar.pieces.where((p) => _selectedPieceIds.contains(p.id)).length;
      return Container(
        key: const Key('homeCalendar.selectionBar'),
        padding: const EdgeInsets.fromLTRB(8, 5, 6, 5),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              kCalendarAiBlue.withValues(alpha: 0.16),
              AppTheme.primary.withValues(alpha: 0.10),
            ],
          ),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: kCalendarAiBlue.withValues(alpha: 0.42)),
        ),
        child: Row(
          children: [
            const Icon(Icons.auto_awesome_rounded, size: 14, color: kCalendarAiBlue),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                selectedCount == 0 ? 'Hold dates to select' : '$selectedCount selected',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
              ),
            ),
            TextButton(
              key: const Key('homeCalendar.selectAllBtn'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                foregroundColor: kCalendarAiBlue,
              ),
              onPressed: () {
                setState(() {
                  _selectedPieceIds
                    ..clear()
                    ..addAll(activeCalendar.pieces.where((p) => p.id.isNotEmpty).map((p) => p.id));
                });
                _openSelectionManagerSheet(activeCalendar, autoOverview);
              },
              child: const Text('All', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
            ),
            if (selectedCount > 0) ...[
              const SizedBox(width: 3),
              Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(9),
                child: InkWell(
                  key: const Key('homeCalendar.manageSelectionBtn'),
                  borderRadius: BorderRadius.circular(9),
                  onTap: () => _openSelectionManagerSheet(activeCalendar, autoOverview),
                  child: Ink(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF3B82F6), Color(0xFF6366F1)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(9),
                      boxShadow: [
                        BoxShadow(
                          color: kCalendarAiBlue.withValues(alpha: 0.35),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.tune_rounded, size: 12, color: Colors.white),
                        const SizedBox(width: 3),
                        Text(
                          'Actions ($selectedCount)',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            letterSpacing: 0.1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(width: 3),
            InkWell(
              key: const Key('homeCalendar.exitSelectionBtn'),
              borderRadius: BorderRadius.circular(999),
              onTap: () => setState(() {
                _selectDatesMode = false;
                _selectedPieceIds.clear();
              }),
              child: Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated.withValues(alpha: 0.7),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.close_rounded, size: 13.5, color: AppTheme.textSecondary),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      key: const Key('homeCalendar.holdHintStrip'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        children: [
          const Icon(Icons.auto_awesome_rounded, color: kCalendarAiBlue, size: 15),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              activeAutomationsCount == 0
                  ? 'AI Auto Post · Hold to select'
                  : 'AI Auto Post · $activeAutomationsCount active · Hold to select',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 11.5, color: AppTheme.textPrimary),
            ),
          ),
          if (activeAutomationsCount > 0 && autoOverview != null)
            TextButton(
              key: const Key('homeCalendar.overviewBtn'),
              onPressed: () => showCalendarAutomationOverviewSheet(context, activeCalendar, autoOverview),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              ),
              child: const Text('Overview', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
            ),
        ],
      ),
    );
  }

  Widget _buildLegendStrip(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    Widget dotLegend(Color color, String label) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: color == kCalendarTextWhite && isLight
                    ? Border.all(color: const Color(0xFF52525B), width: 0.8)
                    : null,
              ),
            ),
            const SizedBox(width: 4),
            Text(label, style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary)),
          ],
        );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Wrap(
        spacing: 10,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          dotLegend(kCalendarTextWhite, 'Text'),
          dotLegend(kCalendarCarouselGreen, 'Carousel'),
          dotLegend(kCalendarVideoRed, 'Video'),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.auto_awesome_rounded, size: 11, color: kCalendarAiBlue),
              const SizedBox(width: 3),
              Text('AI Auto', style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary)),
            ],
          ),
          Text(
            'Top lines: Scheduled · Bottom dots: Calendar',
            style: TextStyle(fontSize: 10, color: AppTheme.textMuted),
          ),
        ],
      ),
    );
  }

  void _navigateToPostLocation(BuildContext context, String postId) {
    context.push('/posts/$postId');
  }

  void _navigateToLibraryItem(BuildContext context, VaultItem item) {
    ref.read(pendingLibraryTargetProvider.notifier).state = LibraryNavigationTarget(
      folderId: item.folderId,
      itemId: item.id,
    );
    context.go('/library');
  }

  void _navigateToCalendarPiece(BuildContext context, String calendarId, String pieceId) {
    context.push('/planner/script?calendarId=$calendarId&pieceId=$pieceId');
  }

  Future<void> _openUnifiedDaySheet(
    BuildContext outerContext, {
    required DateTime day,
    required List<SocialPost> inMonthPosts,
    required ContentCalendar? activeCalendar,
  }) async {
    final dayPosts = inMonthPosts.where((p) => DateUtils.isSameDay(p.scheduledFor, day)).toList()
      ..sort((a, b) => (a.scheduledFor ?? day).compareTo(b.scheduledFor ?? day));
    final allFolders = ref.read(vaultFoldersProvider).valueOrNull ??
        await ref.read(vaultFoldersProvider.future).catchError((_) => <VaultFolder>[]);
    final allVaultItems = ref.read(vaultItemsProvider).valueOrNull ??
        await ref.read(vaultItemsProvider.future).catchError((_) => <VaultItem>[]);
    if (!outerContext.mounted) return;
    final folderNames = {for (final f in allFolders) f.id: f.name};

    final dayVaultItems = const <VaultItem>[];

    final loadedCalendars = ref.read(calendarsProvider).valueOrNull ?? const <ContentCalendar>[];
    final seenPieceIds = <String>{};
    final dayPieces = <CalendarPiece>[];
    final sourceCalendars = <ContentCalendar>[
      ?activeCalendar,
      ...loadedCalendars.where((c) => c.projectId == widget.projectId && c.status != CalendarStatus.failed),
    ];
    for (final cal in sourceCalendars) {
      for (final piece in cal.pieces) {
        if (seenPieceIds.contains(piece.id)) continue;
        final pieceDate = piece.dateScheduled;
        if (pieceDate != null && DateUtils.isSameDay(pieceDate, day)) {
          seenPieceIds.add(piece.id);
          dayPieces.add(piece);
        }
      }
    }

    await showModalBottomSheet<void>(
      context: outerContext,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => UnifiedDayContentSheet(
        outerContext: outerContext,
        projectId: widget.projectId,
        day: day,
        dayPosts: dayPosts,
        dayPieces: dayPieces,
        dayVaultItems: dayVaultItems,
        folderNames: folderNames,
        allVaultItems: allVaultItems,
        activeCalendar: activeCalendar,
        onSchedulePost: () {
          final at = DateTime(day.year, day.month, day.day, 10);
          outerContext.push(
            '/posts/new?projectId=${widget.projectId}&date=${Uri.encodeQueryComponent(at.toIso8601String())}',
          );
        },
        onOpenPost: (postId) => _navigateToPostLocation(outerContext, postId),
        onDeletePost: (post) => _confirmAndDeletePost(outerContext, post),
        onOpenLibraryItem: (item) => _navigateToLibraryItem(outerContext, item),
        onOpenCalendarPieceScript: (calId, pieceId) => _navigateToCalendarPiece(outerContext, calId, pieceId),
        onCreate2dForPiece: (cal, piece) => openCalendarPieceIn2dStudio(outerContext, ref, cal, piece),
      ),
    );
  }
}

class _SwipeableMonthPager extends StatelessWidget {
  const _SwipeableMonthPager({
    required this.controller,
    required this.initialPage,
    required this.currentMonth,
    required this.monthForPage,
    required this.onPageChanged,
    required this.pageBuilder,
  });

  final PageController controller;
  final int initialPage;
  final DateTime currentMonth;
  final DateTime Function(int page) monthForPage;
  final ValueChanged<int> onPageChanged;
  final Widget Function(DateTime month) pageBuilder;

  static const double _cellAspectRatio = 0.68;
  static const double _gridSpacing = 3;

  int _rowsForMonth(DateTime m) {
    final first = DateTime(m.year, m.month);
    final lead = first.weekday % 7; // Sunday first
    final days = DateUtils.getDaysInMonth(m.year, m.month);
    return ((lead + days) / 7).ceil();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 340.0;
        final cellW = ((maxW - (_gridSpacing * 6)) / 7).clamp(24.0, 90.0);
        final cellH = cellW / _cellAspectRatio;
        final rows = _rowsForMonth(currentMonth);
        // Weekday header (~16) + gap (4) + grid height (rows * cellH + (rows - 1) * spacing + 4)
        final pagerHeight = 20.0 + (rows * cellH) + ((rows - 1) * _gridSpacing) + 6.0;

        return AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          height: pagerHeight,
          child: PageView.builder(
            key: const Key('homeCalendar.monthPager'),
            controller: controller,
            onPageChanged: onPageChanged,
            itemBuilder: (_, page) => pageBuilder(monthForPage(page)),
          ),
        );
      },
    );
  }
}

class _SplitHomeMonthGrid extends StatelessWidget {
  const _SplitHomeMonthGrid({
    required this.month,
    required this.posts,
    required this.calendarPieces,
    required this.automationByPieceId,
    required this.selectedDay,
    required this.selectDatesMode,
    required this.selectedPieceIds,
    required this.onTapDay,
    this.onLongPressDay,
  });

  final DateTime month;
  final List<SocialPost> posts;
  final List<CalendarPiece> calendarPieces;
  final Map<String, VideoCalendarAutomation> automationByPieceId;
  final DateTime? selectedDay;
  final bool selectDatesMode;
  final Set<String> selectedPieceIds;
  final void Function(DateTime date, List<CalendarPiece> dayPieces) onTapDay;
  final void Function(DateTime date, List<CalendarPiece> dayPieces)? onLongPressDay;

  static const double _cellAspectRatio = 0.68;
  static const double _gridSpacing = 3;

  @override
  Widget build(BuildContext context) {
    final first = DateTime(month.year, month.month);
    final lead = first.weekday % 7; // Sunday first
    final days = DateUtils.getDaysInMonth(month.year, month.month);
    final cells = ((lead + days) / 7).ceil() * 7;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final isLight = AppTheme.isLightOf(context);
    const todayGold = Color(0xFFF59E0B);

    return Column(
      children: [
        Row(
          children: [
            for (final w in const ['S', 'M', 'T', 'W', 'T', 'F', 'S'])
              Expanded(
                child: SizedBox(
                  height: 16,
                  child: Center(
                    child: Text(w, style: Theme.of(context).textTheme.labelSmall),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Expanded(
          child: GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            itemCount: cells,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              crossAxisSpacing: _gridSpacing,
              mainAxisSpacing: _gridSpacing,
              childAspectRatio: _cellAspectRatio,
            ),
            itemBuilder: (_, i) {
              final dayNum = i - lead + 1;
              if (dayNum < 1 || dayNum > days) return const SizedBox.shrink();
              final date = DateTime(month.year, month.month, dayNum);
              final dayPosts = posts.where((p) => DateUtils.isSameDay(p.scheduledFor, date)).toList();
              final dayPieces = calendarPieces
                  .where((p) => p.dateScheduled != null && DateUtils.isSameDay(p.dateScheduled, date))
                  .toList();

              final dayAutomations = dayPieces
                  .map((p) => automationByPieceId[p.id])
                  .whereType<VideoCalendarAutomation>()
                  .where((a) => a.enabled && a.status != 'DISABLED')
                  .toList();
              final hasFailedAuto = dayAutomations.any((a) => a.isFailed);
              final hasAi = !hasFailedAuto && dayAutomations.isNotEmpty && !date.isBefore(today);
              final allAutomated = dayPieces.isNotEmpty &&
                  dayPieces.every((p) {
                    final a = automationByPieceId[p.id];
                    return a != null && a.enabled && a.status != 'DISABLED';
                  });

              final isSel = DateUtils.isSameDay(selectedDay, date);
              final isMultiSel = selectDatesMode &&
                  dayPieces.isNotEmpty &&
                  dayPieces.any((p) => selectedPieceIds.contains(p.id));
              final isToday = DateUtils.isSameDay(today, date);

              return InkWell(
                key: Key('calendarDay.$dayNum'),
                borderRadius: BorderRadius.circular(8),
                onTap: () => onTapDay(date, dayPieces),
                onLongPress: onLongPressDay == null ? null : () => onLongPressDay!(date, dayPieces),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 3),
                  decoration: BoxDecoration(
                    color: isMultiSel
                        ? kCalendarAiBlue.withValues(alpha: 0.24)
                        : hasFailedAuto
                            ? AppTheme.error.withValues(alpha: 0.14)
                            : isSel
                                ? AppTheme.primary.withValues(alpha: 0.20)
                                : isToday
                                    ? todayGold.withValues(alpha: 0.14)
                                    : AppTheme.background.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isMultiSel
                          ? kCalendarAiBlue
                          : hasFailedAuto
                              ? AppTheme.error.withValues(alpha: 0.8)
                              : isToday
                                  ? todayGold
                                  : isSel
                                      ? AppTheme.primary
                                      : hasAi
                                          ? kCalendarAiBlue.withValues(alpha: 0.55)
                                          : AppTheme.border,
                      width: (isMultiSel || hasFailedAuto || isToday || isSel || hasAi) ? 1.4 : 0.9,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Day number + optional AI Sparkle / Failure / Checkmark
                      Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '$dayNum',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    height: 1.0,
                                    fontWeight: (isToday || hasFailedAuto || dayPieces.isNotEmpty || dayPosts.isNotEmpty)
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                    color: hasFailedAuto
                                        ? AppTheme.error
                                        : isToday
                                            ? todayGold
                                            : AppTheme.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (isMultiSel)
                            const Icon(Icons.check_circle_rounded, size: 9.5, color: kCalendarAiBlue)
                          else if (hasFailedAuto)
                            Icon(Icons.error_outline_rounded, size: 9.5, color: AppTheme.error)
                          else if (selectDatesMode && allAutomated && !date.isBefore(today))
                            Icon(Icons.lock_outline_rounded, size: 9, color: AppTheme.textMuted)
                          else if (hasAi)
                            const Icon(Icons.auto_awesome_rounded, size: 9.5, color: kCalendarAiBlue),
                        ],
                      ),
                      const SizedBox(height: 2),
                      // Top half: Scheduled Posts as format-colored LINES
                      Expanded(
                        child: dayPosts.isEmpty
                            ? const SizedBox.shrink()
                            : LayoutBuilder(
                                builder: (_, halfBox) => SizedBox(
                                  width: halfBox.maxWidth,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.center,
                                    child: SizedBox(
                                      width: halfBox.maxWidth,
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          for (final p in dayPosts.take(2))
                                            () {
                                              final lineColor = scheduledPostFormatColor(p);
                                              return Container(
                                                margin: const EdgeInsets.only(bottom: 1.5),
                                                height: 3,
                                                decoration: BoxDecoration(
                                                  color: lineColor,
                                                  borderRadius: BorderRadius.circular(99),
                                                  border: lineColor == kCalendarTextWhite && isLight
                                                      ? Border.all(color: const Color(0xFF52525B), width: 0.4)
                                                      : null,
                                                ),
                                              );
                                            }(),
                                          if (dayPosts.length > 2)
                                            Text(
                                              '+${dayPosts.length - 2}',
                                              textAlign: TextAlign.right,
                                              style: TextStyle(fontSize: 7.5, height: 1.0, color: AppTheme.textMuted),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                      // Subtle divider between Scheduled Posts (top) & Content Calendar (bottom)
                      Divider(
                        height: 2,
                        thickness: 0.6,
                        color: AppTheme.borderSubtle.withValues(alpha: 0.65),
                      ),
                      // Bottom half: Content Calendar items as format-colored DOTS
                      Expanded(
                        child: dayPieces.isEmpty
                            ? const SizedBox.shrink()
                            : FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.center,
                                child: Wrap(
                                  alignment: WrapAlignment.center,
                                  runAlignment: WrapAlignment.center,
                                  spacing: 2,
                                  runSpacing: 2,
                                  children: [
                                    for (final piece in dayPieces.take(3))
                                      () {
                                        final dotColor = calendarPieceFormatColor(piece);
                                        return Container(
                                          width: 5.5,
                                          height: 5.5,
                                          decoration: BoxDecoration(
                                            color: dotColor,
                                            shape: BoxShape.circle,
                                            border: dotColor == kCalendarTextWhite && isLight
                                                ? Border.all(color: const Color(0xFF52525B), width: 0.5)
                                                : null,
                                          ),
                                        );
                                      }(),
                                    if (dayPieces.length > 3)
                                      Text(
                                        '+${dayPieces.length - 3}',
                                        style: TextStyle(fontSize: 7.5, height: 1.0, color: AppTheme.textMuted),
                                      ),
                                  ],
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
