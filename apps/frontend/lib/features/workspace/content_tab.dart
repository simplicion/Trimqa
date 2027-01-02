import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/services/active_tasks_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/project.dart';
import '../../data/models/social_post.dart';
import '../dashboard/studio_dashboard_screen.dart';
import '../posts/post_providers.dart';
import '../projects/project_provider.dart';
import '../shared_content/carousel_v2_models.dart';
import '../shared_content/content_viewer_sheet.dart';
import '../video_agent/models/video_agent_models.dart';
import '../video_agent/providers/video_agent_providers.dart';
import 'content_feed_provider.dart';

/// Initial preset section when navigated from `/projects/:id/content` or `/projects/:id/publishing`.
enum ContentSection { all, publishing }

/// Unified Content workspace screen: search bar, status filter chips (All, In Progress, Draft,
/// Scheduled, Published, Failed), unified cards for Posts + Carousels + 2D Videos + Shared Content,
/// one-tap [ContentViewerSheet] preview, and multi-select bulk delete for Posts.
class ContentTab extends ConsumerStatefulWidget {
  const ContentTab({
    super.key,
    required this.project,
    this.initialSection = ContentSection.all,
  });

  final Project project;
  final ContentSection initialSection;

  @override
  ConsumerState<ContentTab> createState() => _ContentTabState();
}

class _ContentTabState extends ConsumerState<ContentTab> {
  final TextEditingController _searchCtl = TextEditingController();
  late ContentFilter _filter =
      widget.initialSection == ContentSection.publishing ? ContentFilter.scheduled : ContentFilter.all;
  String _search = '';
  bool _selectMode = false;
  final Set<String> _selectedPostIds = {};
  bool _deleting = false;
  Timer? _liveRefreshTimer;

  @override
  void initState() {
    super.initState();
    _liveRefreshTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted) return;
      final items = ref.read(unifiedContentFeedProvider(widget.project.id)).valueOrNull;
      if (items != null && items.any((i) => i.isInProgress)) {
        ref.invalidate(projectCarouselSessionsProvider(widget.project.id));
        ref.invalidate(videoRenderJobsProvider);
      }
    });
  }

  @override
  void dispose() {
    _liveRefreshTimer?.cancel();
    _searchCtl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ContentTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSection != widget.initialSection) {
      _filter =
          widget.initialSection == ContentSection.publishing ? ContentFilter.scheduled : ContentFilter.all;
    }
  }

  void _toggleSelect(String postId, bool selected) {
    setState(() {
      if (selected) {
        _selectedPostIds.add(postId);
      } else {
        _selectedPostIds.remove(postId);
      }
    });
  }

  void _refreshAll() {
    ref.invalidate(projectPostsProvider(PostQuery(projectId: widget.project.id)));
    ref.invalidate(projectCarouselSessionsProvider(widget.project.id));
    ref.invalidate(videoRenderJobsProvider);
  }

  Future<void> _deleteSinglePost(SocialPost post) async {
    final ok = await confirm(
      context,
      title: 'Delete post?',
      message: 'Remove "${post.displayTitle}"${post.status == PostStatus.scheduled ? ' and cancel its scheduled publish' : ''}?',
      action: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    setState(() => _deleting = true);
    try {
      await ref.read(socialApiProvider).deletePost(post.id);
      _selectedPostIds.remove(post.id);
      _refreshAll();
      ref.invalidate(projectDashboardProvider(widget.project.id));
      ref.invalidate(projectActivityProvider(widget.project.id));
      if (mounted) showSuccess(context, 'Post deleted');
    } catch (e) {
      if (mounted) showError(context, 'Could not delete post: ${errorText(e)}');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Future<void> _deleteSelectedPosts() async {
    if (_selectedPostIds.isEmpty) return;
    final count = _selectedPostIds.length;
    final ok = await confirm(
      context,
      title: 'Delete $count ${count == 1 ? 'post' : 'posts'}?',
      message: 'Selected drafts, created posts, and scheduled posts will be permanently deleted.',
      action: 'Delete ($count)',
      destructive: true,
    );
    if (!ok) return;
    setState(() => _deleting = true);
    try {
      final deleted = await ref.read(socialApiProvider).bulkDeletePosts(_selectedPostIds.toList());
      _selectedPostIds.clear();
      _selectMode = false;
      _refreshAll();
      ref.invalidate(projectDashboardProvider(widget.project.id));
      ref.invalidate(projectActivityProvider(widget.project.id));
      if (mounted) showSuccess(context, 'Deleted $deleted ${deleted == 1 ? 'post' : 'posts'}');
    } catch (e) {
      if (mounted) showError(context, 'Could not delete selected posts: ${errorText(e)}');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  void _openItemViewer(UnifiedContentItem item) {
    switch (item.kind) {
      case UnifiedContentKind.post:
        final p = item.post!;
        showContentViewerSheet(
          context,
          target: ContentViewerTarget.post(
            projectId: widget.project.id,
            post: p,
            onDelete: p.status == PostStatus.publishing ? null : () => _deleteSinglePost(p),
          ),
        );
      case UnifiedContentKind.carouselSession:
        final s = item.carouselSession!;
        showContentViewerSheet(
          context,
          target: ContentViewerTarget.carouselSession(
            projectId: widget.project.id,
            sessionId: s.id,
            title: s.topicOrPrompt.isNotEmpty ? s.topicOrPrompt : 'Carousel Deck',
            initialSession: s,
          ),
        );
      case UnifiedContentKind.videoJob:
        final j = item.videoJob!;
        showContentViewerSheet(
          context,
          target: ContentViewerTarget.videoJob(
            projectId: widget.project.id,
            jobId: j.id,
            initialJob: j,
          ),
        );
      case UnifiedContentKind.sharedTask:
        showContentViewerSheet(
          context,
          target: ContentViewerTarget.sharedTask(
            projectId: widget.project.id,
            task: item.sharedTask!,
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final feedAsync = ref.watch(unifiedContentFeedProvider(widget.project.id));
    final allItems = feedAsync.valueOrNull ?? const <UnifiedContentItem>[];
    final searched = _search.isEmpty
        ? allItems
        : allItems.where((i) => i.searchableText.contains(_search)).toList();
    final filtered = searched.where((i) => i.matchesFilter(_filter)).toList();

    final deletableIds = filtered
        .where((i) => i.kind == UnifiedContentKind.post && i.post!.status != PostStatus.publishing)
        .map((i) => i.post!.id)
        .toList();
    final allSelected = deletableIds.isNotEmpty && deletableIds.every(_selectedPostIds.contains);
    final reauth = widget.project.socialAccounts.where((a) => a.needsAttention).toList();

    return Column(
      children: [
        if (reauth.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: SectionCard(
              borderColor: AppTheme.error.withValues(alpha: 0.5),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                '${reauth.map((a) => a.accountName).join(', ')} must be re-authorized before posts to them can publish.',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: TextField(
            key: const Key('content.searchInput'),
            controller: _searchCtl,
            style: const TextStyle(fontSize: 13.5),
            onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
            decoration: searchFieldDecoration(
              'Search content',
              showClear: _search.isNotEmpty,
              onClear: () {
                _searchCtl.clear();
                setState(() => _search = '');
              },
            ),
          ),
        ),
        if (_selectMode)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Container(
              key: const Key('content.selectionBar'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.surfaceElevated,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: Row(
                children: [
                  Flexible(
                    child: TextButton(
                      key: const Key('content.selectAllBtn'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      ),
                      onPressed: _deleting
                          ? null
                          : () => setState(() {
                                if (allSelected) {
                                  _selectedPostIds.removeAll(deletableIds);
                                } else {
                                  _selectedPostIds.addAll(deletableIds);
                                }
                              }),
                      child: Text(
                        allSelected ? 'Deselect All' : 'Select All (${deletableIds.length})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    ),
                    onPressed: _deleting
                        ? null
                        : () => setState(() {
                              _selectMode = false;
                              _selectedPostIds.clear();
                            }),
                    child: const Text('Cancel'),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const Key('content.bulkDeleteBtn'),
                    onPressed: (_selectedPostIds.isEmpty || _deleting) ? null : _deleteSelectedPosts,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.error,
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    ),
                    icon: const Icon(Icons.delete_outline_rounded, size: 15),
                    label: Text(
                      _deleting ? 'Deleting...' : 'Delete (${_selectedPostIds.length})',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        SizedBox(
          height: 46,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            children: [
              for (final f in ContentFilter.values) ...[
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: Key('content.filter.${f.name}'),
                    visualDensity: VisualDensity.compact,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    label: Text(
                      () {
                        final count = allItems.where((i) => i.matchesFilter(f)).length;
                        return count > 0 ? '${f.label} ($count)' : f.label;
                      }(),
                      style: const TextStyle(fontSize: 12),
                    ),
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: AsyncBody<List<UnifiedContentItem>>(
            value: feedAsync,
            onRetry: _refreshAll,
            builder: (_) {
              if (filtered.isEmpty) {
                return EmptyView(
                  icon: Icons.article_rounded,
                  title: allItems.isEmpty ? 'No content yet' : 'No matching ${_filter.label.toLowerCase()} content',
                );
              }
              return RefreshIndicator(
                onRefresh: () async => _refreshAll(),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                  children: [
                    for (final item in filtered)
                      if (item.kind == UnifiedContentKind.post)
                        PostTile(
                          post: item.post!,
                          onTapOverride: () => _openItemViewer(item),
                          selectable: _selectMode && item.post!.status != PostStatus.publishing,
                          selected: _selectedPostIds.contains(item.post!.id),
                          onSelectedChanged: (sel) => _toggleSelect(item.post!.id, sel),
                          onLongPress: item.post!.status == PostStatus.publishing
                              ? null
                              : () => setState(() {
                                    _selectMode = true;
                                    _selectedPostIds.add(item.post!.id);
                                  }),
                          onDelete: item.post!.status == PostStatus.publishing
                              ? null
                              : () => _deleteSinglePost(item.post!),
                        )
                      else
                        _UnifiedWorkCard(
                          item: item,
                          onTap: () => _openItemViewer(item),
                        ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _UnifiedWorkCard extends StatelessWidget {
  const _UnifiedWorkCard({required this.item, required this.onTap});

  final UnifiedContentItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (IconData icon, String kindTag, String title, String subtitle, int? progress, Color accentColor) =
        switch (item.kind) {
      UnifiedContentKind.carouselSession => _describeCarousel(item.carouselSession!),
      UnifiedContentKind.videoJob => _describeVideo(item.videoJob!),
      UnifiedContentKind.sharedTask => _describeTask(item.sharedTask!),
      UnifiedContentKind.post => (
          Icons.article_rounded,
          'POST',
          item.post!.displayTitle,
          item.post!.status.label,
          null,
          item.post!.status.color,
        ),
    };

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SectionCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        borderColor: item.isInProgress
            ? accentColor.withValues(alpha: 0.45)
            : (item.isFailed ? AppTheme.error.withValues(alpha: 0.45) : null),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 3.5,
                  height: 36,
                  decoration: BoxDecoration(
                    color: accentColor,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, size: 17, color: accentColor),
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
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: accentColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              kindTag,
                              style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: accentColor),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: item.isFailed ? AppTheme.error : AppTheme.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (progress != null && item.isInProgress) ...[
                  const SizedBox(width: 6),
                  Text(
                    '$progress%',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: accentColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ] else
                  Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.textMuted),
              ],
            ),
            if (progress != null && item.isInProgress) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: progress.clamp(4, 100) / 100.0,
                  minHeight: 4,
                  backgroundColor: accentColor.withValues(alpha: 0.16),
                  color: accentColor,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static (IconData, String, String, String, int?, Color) _describeCarousel(CarouselRenderSessionV2 s) {
    final title = s.topicOrPrompt.trim().isNotEmpty ? s.topicOrPrompt.trim() : 'Carousel Deck';
    if (!s.isFinished) {
      return (
        Icons.view_carousel_rounded,
        'CAROUSEL',
        title,
        s.progressMessage.isNotEmpty ? s.progressMessage : 'Coding slides & visuals…',
        s.progressPercent,
        AppTheme.primary,
      );
    }
    if (s.isFailed) {
      return (
        Icons.view_carousel_rounded,
        'CAROUSEL · FAILED',
        title,
        s.errorMessage ?? 'Generation failed — tap to retry',
        null,
        AppTheme.error,
      );
    }
    return (
      Icons.view_carousel_rounded,
      'CAROUSEL · READY',
      title,
      '${s.slideUrls.length} slides ready · Tap to view & post',
      null,
      AppTheme.success,
    );
  }

  static (IconData, String, String, String, int?, Color) _describeVideo(VideoRenderJob j) {
    final title = j.socialTitle?.trim().isNotEmpty == true
        ? j.socialTitle!.trim()
        : (j.prompt.trim().isNotEmpty ? j.prompt.trim() : 'AI Studio Video');
    if (j.isActive) {
      return (
        Icons.movie_creation_rounded,
        'AI VIDEO',
        title,
        j.progressMessage?.isNotEmpty == true ? j.progressMessage! : 'Rendering AI video frames…',
        j.progressPercent,
        AppTheme.primary,
      );
    }
    if (j.isFailed || j.isCancelled) {
      return (
        Icons.movie_creation_rounded,
        'AI VIDEO · FAILED',
        title,
        j.errorMessage ?? 'Render stopped — tap for details',
        null,
        AppTheme.error,
      );
    }
    return (
      Icons.movie_creation_rounded,
      'AI VIDEO · READY',
      title,
      'Video ready · Tap to watch & post',
      null,
      AppTheme.success,
    );
  }

  static (IconData, String, String, String, int?, Color) _describeTask(ActiveTaskItem t) {
    return (
      t.icon,
      'PROCESSING',
      t.title,
      t.status == ActiveTaskStatus.failed ? (t.errorMessage ?? t.stage) : t.stage,
      t.status == ActiveTaskStatus.running ? t.progress : null,
      t.status == ActiveTaskStatus.failed ? AppTheme.error : AppTheme.primary,
    );
  }
}
