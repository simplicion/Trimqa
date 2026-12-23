import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/social_post.dart';
import '../posts/post_providers.dart';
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

/// Inline Home calendar (month grid only — no list view toggle) plus the latest upcoming 3 posts below it.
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
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime? _selectedDay;

  PostQuery get _query => PostQuery(
        projectId: widget.projectId,
        from: _month,
        to: DateTime(_month.year, _month.month + 1),
      );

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
    return merged.take(3).toList();
  }

  @override
  Widget build(BuildContext context) {
    final postsAsync = ref.watch(projectPostsProvider(_query));
    final loadedPosts = postsAsync.valueOrNull ?? const <SocialPost>[];
    final inMonth = loadedPosts
        .where((p) => p.scheduledFor != null && p.scheduledFor!.year == _month.year && p.scheduledFor!.month == _month.month)
        .toList()
      ..sort((a, b) => a.scheduledFor!.compareTo(b.scheduledFor!));
    final clashes = findCannibalization(inMonth);
    final upcoming = _mergeUpcoming(loadedPosts);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: 'Previous month',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.chevron_left_rounded),
                    onPressed: () => setState(() {
                      _month = DateTime(_month.year, _month.month - 1);
                      _selectedDay = null;
                    }),
                  ),
                  Expanded(
                    child: Text(
                      DateFormat('MMMM yyyy').format(_month),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next month',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.chevron_right_rounded),
                    onPressed: () => setState(() {
                      _month = DateTime(_month.year, _month.month + 1);
                      _selectedDay = null;
                    }),
                  ),
                ],
              ),
              if (postsAsync.isLoading && postsAsync.valueOrNull == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
                )
              else if (postsAsync.hasError && postsAsync.valueOrNull == null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: ErrorView(
                    error: postsAsync.error!,
                    compact: true,
                    onRetry: () => ref.invalidate(projectPostsProvider(_query)),
                  ),
                )
              else ...[
                if (loadedPosts.length >= 200)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: StatusChip(
                      label: 'Showing first 200 posts',
                      color: AppTheme.warning,
                      icon: Icons.warning_rounded,
                    ),
                  ),
                _HomeMonthGrid(
                  month: _month,
                  posts: inMonth,
                  selected: _selectedDay,
                  onSelect: (d) => setState(() {
                    _selectedDay = DateUtils.isSameDay(_selectedDay, d) ? null : d;
                  }),
                ),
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
                if (_selectedDay != null) ..._dayDetail(context, inMonth),
              ],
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
            for (final post in upcoming.skip(1).take(2)) PostTile(post: post),
          ],
        ],
      ],
    );
  }

  List<Widget> _dayDetail(BuildContext context, List<SocialPost> inMonth) {
    final d = _selectedDay!;
    final dayPosts = inMonth.where((p) => DateUtils.isSameDay(p.scheduledFor, d)).toList();
    return [
      const Divider(height: 18),
      Row(
        children: [
          Expanded(
            child: Text(
              DateFormat('EEEE d MMMM').format(d).toUpperCase(),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: () {
              final at = DateTime(d.year, d.month, d.day, 10);
              context.push('/posts/new?projectId=${widget.projectId}&date=${Uri.encodeQueryComponent(at.toIso8601String())}');
            },
            icon: const Icon(Icons.add_rounded, size: 16),
            label: const Text('Add'),
          ),
          IconButton(
            tooltip: 'Close day',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close_rounded, size: 16),
            onPressed: () => setState(() => _selectedDay = null),
          ),
        ],
      ),
      if (dayPosts.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text('No posts on this day.', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
        )
      else
        for (final p in dayPosts) PostTile(post: p),
    ];
  }
}

class _HomeMonthGrid extends StatelessWidget {
  const _HomeMonthGrid({
    required this.month,
    required this.posts,
    required this.selected,
    required this.onSelect,
  });

  final DateTime month;
  final List<SocialPost> posts;
  final DateTime? selected;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final first = DateTime(month.year, month.month);
    final lead = first.weekday % 7; // Sunday first
    final days = DateUtils.getDaysInMonth(month.year, month.month);
    final cells = ((lead + days) / 7).ceil() * 7;
    final today = DateTime.now();

    return Column(
      children: [
        Row(
          children: [
            for (final w in ['S', 'M', 'T', 'W', 'T', 'F', 'S'])
              Expanded(
                child: Center(
                  child: Text(w, style: Theme.of(context).textTheme.labelSmall),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: cells,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            childAspectRatio: 0.9,
          ),
          itemBuilder: (_, i) {
            final dayNum = i - lead + 1;
            if (dayNum < 1 || dayNum > days) return const SizedBox.shrink();
            final date = DateTime(month.year, month.month, dayNum);
            final dayPosts = posts.where((p) => DateUtils.isSameDay(p.scheduledFor, date)).toList();
            final isSel = DateUtils.isSameDay(selected, date);
            final isToday = DateUtils.isSameDay(today, date);
            return InkWell(
              key: Key('calendarDay.$dayNum'),
              borderRadius: BorderRadius.circular(6),
              onTap: () => onSelect(date),
              child: Container(
                margin: const EdgeInsets.all(1.5),
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: isSel ? AppTheme.primary.withValues(alpha: 0.2) : AppTheme.background.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: isToday ? AppTheme.primary : AppTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '$dayNum',
                          style: TextStyle(fontSize: 10.5, fontWeight: isToday ? FontWeight.w800 : FontWeight.w500),
                        ),
                        if (dayPosts.length > 2) ...[
                          const Spacer(),
                          Flexible(
                            child: Text(
                              '+${dayPosts.length - 2}',
                              overflow: TextOverflow.clip,
                              style: TextStyle(fontSize: 8.5, color: AppTheme.textSecondary),
                            ),
                          ),
                        ],
                      ],
                    ),
                    for (final p in dayPosts.take(2))
                      Container(
                        margin: const EdgeInsets.only(top: 2),
                        height: 4,
                        decoration: BoxDecoration(
                          color: p.status.color,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
