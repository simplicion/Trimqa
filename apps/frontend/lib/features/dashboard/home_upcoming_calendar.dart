import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/content_calendar.dart';
import '../../data/models/social_post.dart';
import '../../data/models/vault_item.dart';
import '../library/vault_provider.dart';
import '../planner/planner_providers.dart';
import '../posts/post_providers.dart';
import '../projects/project_provider.dart';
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

  @override
  Widget build(BuildContext context) {
    ref.watch(vaultFoldersProvider);
    ref.watch(vaultItemsProvider);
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
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragEnd: (details) {
                    final vx = details.primaryVelocity ?? 0;
                    if (vx.abs() < 220) return;
                    setState(() {
                      _month = vx > 0
                          ? DateTime(_month.year, _month.month - 1)
                          : DateTime(_month.year, _month.month + 1);
                      _selectedDay = null;
                    });
                  },
                  child: _HomeMonthGrid(
                    month: _month,
                    posts: inMonth,
                    selected: _selectedDay,
                    onSelect: (d) {
                      setState(() => _selectedDay = d);
                      _showDayContentBottomSheet(context, d, inMonth);
                    },
                  ),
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

  VaultItem? _findLinkedVaultItem(SocialPost post, List<VaultItem> vaultItems) {
    if (post.calendarPieceId != null && post.calendarPieceId!.isNotEmpty) {
      final byPiece = vaultItems.where((it) => it.pieceId == post.calendarPieceId).firstOrNull;
      if (byPiece != null) return byPiece;
    }
    final media = <String>[
      if (post.finalVideoUrl != null) post.finalVideoUrl!,
      ...post.rawMediaUrls,
      ...post.mediaUrls,
    ];
    for (final raw in media) {
      final seg = raw.split('/').last.split('?').first;
      if (seg.isEmpty) continue;
      final match = vaultItems.where((it) => (it.localPath?.endsWith(seg) ?? false) || it.name == seg).firstOrNull;
      if (match != null) return match;
    }
    return null;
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

  Future<void> _showDayContentBottomSheet(
    BuildContext outerContext,
    DateTime day,
    List<SocialPost> inMonth,
  ) async {
    final dayPosts = inMonth.where((p) => DateUtils.isSameDay(p.scheduledFor, day)).toList()
      ..sort((a, b) => (a.scheduledFor ?? day).compareTo(b.scheduledFor ?? day));
    final allFolders = ref.read(vaultFoldersProvider).valueOrNull ??
        await ref.read(vaultFoldersProvider.future).catchError((_) => <VaultFolder>[]);
    final allVaultItems = ref.read(vaultItemsProvider).valueOrNull ??
        await ref.read(vaultItemsProvider.future).catchError((_) => <VaultItem>[]);
    if (!outerContext.mounted) return;
    final folderNames = {for (final f in allFolders) f.id: f.name};

    final pieceIdsOnDay = {
      for (final p in dayPosts)
        if (p.calendarPieceId != null && p.calendarPieceId!.isNotEmpty) p.calendarPieceId!,
    };
    final dayVaultItems = allVaultItems.where((it) {
      if (it.pieceId != null && pieceIdsOnDay.contains(it.pieceId)) return true;
      return DateUtils.isSameDay(it.updatedAt, day) || DateUtils.isSameDay(it.createdAt, day);
    }).toList();

    final loadedCalendars = ref.read(calendarsProvider).valueOrNull ?? const <ContentCalendar>[];
    final dayPieces = <CalendarPiece>[];
    for (final cal in loadedCalendars) {
      if (cal.projectId != widget.projectId || cal.status == CalendarStatus.failed) continue;
      for (final piece in cal.pieces) {
        if (pieceIdsOnDay.contains(piece.id)) continue;
        final pieceDate = piece.dateScheduled;
        if (pieceDate != null && DateUtils.isSameDay(pieceDate, day)) {
          dayPieces.add(piece);
        }
      }
    }

    final totalCount = dayPosts.length + dayVaultItems.length + dayPieces.length;

    await showModalBottomSheet<void>(
      context: outerContext,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return Container(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(sheetCtx).size.height * 0.78),
          decoration: AppDecorations.sheet(),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const AppSheetGrabHandle(),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AppTheme.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppTheme.primary.withValues(alpha: 0.28)),
                        ),
                        child: Icon(Icons.event_note_rounded, color: AppTheme.accent, size: 19),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              DateFormat('EEE, d MMM yyyy').format(day),
                              style: AppTextStyles.sheetTitle(AppTheme.textPrimary).copyWith(fontSize: 16),
                            ),
                            Text(
                              totalCount == 0
                                  ? 'No content scheduled'
                                  : '$totalCount item${totalCount == 1 ? '' : 's'}',
                              style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                            ),
                          ],
                        ),
                      ),
                      TextButton.icon(
                        key: const Key('calendarDaySheet.addPost'),
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.accent,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        ),
                        onPressed: () {
                          Navigator.pop(sheetCtx);
                          final at = DateTime(day.year, day.month, day.day, 10);
                          outerContext.push(
                            '/posts/new?projectId=${widget.projectId}&date=${Uri.encodeQueryComponent(at.toIso8601String())}',
                          );
                        },
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: const Text('Add', style: TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Divider(color: AppTheme.borderSubtle, height: 1),
                  const SizedBox(height: 10),
                  if (totalCount == 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 22),
                      child: Column(
                        children: [
                          Icon(Icons.calendar_today_outlined, size: 28, color: AppTheme.textMuted),
                          const SizedBox(height: 8),
                          Text(
                            'Nothing planned for this date.',
                            style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.pop(sheetCtx);
                              final at = DateTime(day.year, day.month, day.day, 10);
                              outerContext.push(
                                '/posts/new?projectId=${widget.projectId}&date=${Uri.encodeQueryComponent(at.toIso8601String())}',
                              );
                            },
                            icon: const Icon(Icons.add_rounded, size: 16),
                            label: const Text('Schedule Post'),
                          ),
                        ],
                      ),
                    )
                  else
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          if (dayPosts.isNotEmpty) ...[
                            _SheetGroupLabel('Posts (${dayPosts.length})'),
                            const SizedBox(height: 6),
                            for (final post in dayPosts)
                              _DayPostRow(
                                post: post,
                                linkedLibraryItem: _findLinkedVaultItem(post, allVaultItems),
                                onOpenPost: () {
                                  Navigator.pop(sheetCtx);
                                  _navigateToPostLocation(outerContext, post.id);
                                },
                                onDeletePost: post.status == PostStatus.publishing
                                    ? null
                                    : () async {
                                        Navigator.pop(sheetCtx);
                                        await _confirmAndDeletePost(outerContext, post);
                                      },
                                onOpenLibrary: (item) {
                                  Navigator.pop(sheetCtx);
                                  _navigateToLibraryItem(outerContext, item);
                                },
                                onOpenCalendar: (calId, pieceId) {
                                  Navigator.pop(sheetCtx);
                                  _navigateToCalendarPiece(outerContext, calId, pieceId);
                                },
                              ),
                          ],
                          if (dayPieces.isNotEmpty) ...[
                            if (dayPosts.isNotEmpty) const SizedBox(height: 10),
                            _SheetGroupLabel('Content Plan (${dayPieces.length})'),
                            const SizedBox(height: 6),
                            for (final piece in dayPieces)
                              _DayCalendarPieceRow(
                                piece: piece,
                                onTap: () {
                                  Navigator.pop(sheetCtx);
                                  _navigateToCalendarPiece(outerContext, piece.calendarId, piece.id);
                                },
                              ),
                          ],
                          if (dayVaultItems.isNotEmpty) ...[
                            if (dayPosts.isNotEmpty || dayPieces.isNotEmpty) const SizedBox(height: 10),
                            _SheetGroupLabel('Library (${dayVaultItems.length})'),
                            const SizedBox(height: 6),
                            for (final item in dayVaultItems)
                              _DayVaultItemRow(
                                item: item,
                                folderName: item.folderId != null ? folderNames[item.folderId] : null,
                                onTap: () {
                                  Navigator.pop(sheetCtx);
                                  _navigateToLibraryItem(outerContext, item);
                                },
                              ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SheetGroupLabel extends StatelessWidget {
  const _SheetGroupLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: AppTextStyles.sectionLabel(AppTheme.textMuted),
    );
  }
}

class _DayPostRow extends StatelessWidget {
  const _DayPostRow({
    required this.post,
    required this.onOpenPost,
    this.onDeletePost,
    this.linkedLibraryItem,
    this.onOpenLibrary,
    this.onOpenCalendar,
  });

  final SocialPost post;
  final VaultItem? linkedLibraryItem;
  final VoidCallback onOpenPost;
  final VoidCallback? onDeletePost;
  final void Function(VaultItem item)? onOpenLibrary;
  final void Function(String calendarId, String pieceId)? onOpenCalendar;

  @override
  Widget build(BuildContext context) {
    final timeStr = post.scheduledFor != null ? DateFormat('HH:mm').format(post.scheduledFor!.toLocal()) : '';
    final hasCal = (post.calendarId?.isNotEmpty ?? false) && (post.calendarPieceId?.isNotEmpty ?? false);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onOpenPost,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 3,
                      height: 32,
                      decoration: BoxDecoration(
                        color: post.status.color,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            post.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              for (final p in post.platforms.take(3))
                                Padding(
                                  padding: const EdgeInsets.only(right: 4),
                                  child: Icon(p.icon, size: 13, color: p.color),
                                ),
                              Flexible(
                                child: Text(
                                  '${post.status.label}${timeStr.isNotEmpty ? ' · $timeStr' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (onDeletePost != null)
                      IconButton(
                        tooltip: 'Delete post',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                        icon: Icon(Icons.delete_outline_rounded, size: 17, color: AppTheme.textMuted),
                        onPressed: onDeletePost,
                      ),
                    Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.textMuted),
                  ],
                ),
                if (linkedLibraryItem != null || hasCal) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (linkedLibraryItem != null && onOpenLibrary != null)
                        _LocationJumpPill(
                          icon: Icons.folder_outlined,
                          label: 'Open in Library',
                          onTap: () => onOpenLibrary!(linkedLibraryItem!),
                        ),
                      if (hasCal && onOpenCalendar != null)
                        _LocationJumpPill(
                          icon: Icons.calendar_today_outlined,
                          label: 'Calendar Script',
                          onTap: () => onOpenCalendar!(post.calendarId!, post.calendarPieceId!),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DayCalendarPieceRow extends StatelessWidget {
  const _DayCalendarPieceRow({required this.piece, required this.onTap});
  final CalendarPiece piece;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final formatLabel = piece.contentType.isNotEmpty ? piece.contentType : 'Content';
    final title = piece.headline.trim().isNotEmpty ? piece.headline.trim() : formatLabel;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: AppDecorations.iconBadge(AppTheme.accent, radius: 9),
                  child: Icon(Icons.calendar_month_outlined, color: AppTheme.accent, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$formatLabel · ${piece.status.label}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DayVaultItemRow extends StatelessWidget {
  const _DayVaultItemRow({required this.item, this.folderName, required this.onTap});
  final VaultItem item;
  final String? folderName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, color, kind) = switch (item.type) {
      VaultItemType.video => (Icons.videocam_outlined, AppTheme.success, 'Video'),
      VaultItemType.audio => (Icons.audiotrack_outlined, AppTheme.accent, 'Audio'),
      VaultItemType.image => (Icons.image_outlined, AppTheme.primary, 'Image'),
      VaultItemType.document => (Icons.article_outlined, AppTheme.textSecondary, 'Doc'),
      VaultItemType.note => (
          Icons.description_outlined,
          item.noteCategory.color,
          item.noteCategory.label,
        ),
    };
    final location = folderName != null ? 'Library · $folderName' : 'Library';
    final timeStr = DateFormat('HH:mm').format(item.updatedAt.toLocal());

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: AppDecorations.iconBadge(color, radius: 9),
                  child: Icon(icon, color: color, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$kind · $location · $timeStr',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LocationJumpPill extends StatelessWidget {
  const _LocationJumpPill({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: AppTheme.accent),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
            ),
          ],
        ),
      ),
    );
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
            const todayGold = Color(0xFFF59E0B);
            return InkWell(
              key: Key('calendarDay.$dayNum'),
              borderRadius: BorderRadius.circular(6),
              onTap: () => onSelect(date),
              child: Container(
                margin: const EdgeInsets.all(1.5),
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: isSel
                      ? AppTheme.primary.withValues(alpha: 0.2)
                      : isToday
                          ? todayGold.withValues(alpha: 0.14)
                          : AppTheme.background.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: isToday ? todayGold : AppTheme.border,
                    width: isToday ? 1.5 : 1,
                  ),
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
