import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/project.dart';
import '../../data/models/social_post.dart';
import '../dashboard/studio_dashboard_screen.dart';
import '../posts/post_providers.dart';
import '../projects/project_provider.dart';

/// Initial preset section when navigated from `/projects/:id/content` or `/projects/:id/publishing`.
enum ContentSection { all, publishing }

/// Unified Content workspace screen: sleek search bar, status filter chips (All, Draft, Scheduled,
/// Published, Failed, In editing), and long-press multi-select with Select All + Bulk Delete.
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
  late PostStatus? _status =
      widget.initialSection == ContentSection.publishing ? PostStatus.scheduled : null;
  String _search = '';
  bool _selectMode = false;
  final Set<String> _selectedIds = {};
  bool _deleting = false;

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ContentTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSection != widget.initialSection) {
      _status =
          widget.initialSection == ContentSection.publishing ? PostStatus.scheduled : null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = PostQuery(
      projectId: widget.project.id,
      status: _status?.id,
    );
    final posts = ref.watch(projectPostsProvider(q));
    return _buildContentView(context, q, posts);
  }

  void _toggleSelect(String postId, bool selected) {
    setState(() {
      if (selected) {
        _selectedIds.add(postId);
      } else {
        _selectedIds.remove(postId);
      }
    });
  }

  Future<void> _deleteSinglePost(PostQuery q, SocialPost post) async {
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
      _selectedIds.remove(post.id);
      ref.invalidate(projectPostsProvider);
      ref.invalidate(projectDashboardProvider(widget.project.id));
      ref.invalidate(projectActivityProvider(widget.project.id));
      if (mounted) showSuccess(context, 'Post deleted');
    } catch (e) {
      if (mounted) showError(context, 'Could not delete post: ${errorText(e)}');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Future<void> _deleteSelectedPosts(PostQuery q) async {
    if (_selectedIds.isEmpty) return;
    final count = _selectedIds.length;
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
      final deleted = await ref.read(socialApiProvider).bulkDeletePosts(_selectedIds.toList());
      _selectedIds.clear();
      _selectMode = false;
      ref.invalidate(projectPostsProvider);
      ref.invalidate(projectDashboardProvider(widget.project.id));
      ref.invalidate(projectActivityProvider(widget.project.id));
      if (mounted) showSuccess(context, 'Deleted $deleted ${deleted == 1 ? 'post' : 'posts'}');
    } catch (e) {
      if (mounted) showError(context, 'Could not delete selected posts: ${errorText(e)}');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Widget _buildContentView(
    BuildContext context,
    PostQuery q,
    AsyncValue<List<SocialPost>> posts,
  ) {
    final loadedList = posts.valueOrNull ?? const <SocialPost>[];
    final filteredList = _search.isEmpty
        ? loadedList
        : loadedList
            .where((p) => '${p.title ?? ''} ${p.content} ${p.hook ?? ''}'.toLowerCase().contains(_search))
            .toList();
    final deletableIds = filteredList
        .where((p) => p.status != PostStatus.publishing)
        .map((p) => p.id)
        .toList();
    final allSelected = deletableIds.isNotEmpty && deletableIds.every(_selectedIds.contains);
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
                                  _selectedIds.removeAll(deletableIds);
                                } else {
                                  _selectedIds.addAll(deletableIds);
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
                              _selectedIds.clear();
                            }),
                    child: const Text('Cancel'),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const Key('content.bulkDeleteBtn'),
                    onPressed: (_selectedIds.isEmpty || _deleting) ? null : () => _deleteSelectedPosts(q),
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
                      _deleting ? 'Deleting...' : 'Delete (${_selectedIds.length})',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        SizedBox(
          height: 50,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            children: [
              ChoiceChip(
                label: const Text('All'),
                selected: _status == null,
                onSelected: (_) => setState(() => _status = null),
              ),
              for (final s in PostStatus.filterable)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: ChoiceChip(
                    label: Text(s.label),
                    selected: _status == s,
                    onSelected: (_) => setState(() => _status = s),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: AsyncBody<List<SocialPost>>(
            value: posts,
            onRetry: () => ref.invalidate(projectPostsProvider(q)),
            builder: (all) {
              final list = _search.isEmpty
                  ? all
                  : all
                      .where((p) => '${p.title ?? ''} ${p.content} ${p.hook ?? ''}'.toLowerCase().contains(_search))
                      .toList();
              if (list.isEmpty) {
                return EmptyView(
                  icon: Icons.article_rounded,
                  title: all.isEmpty ? 'No content yet' : 'No matches',
                );
              }
              return RefreshIndicator(
                onRefresh: () async => ref.invalidate(projectPostsProvider(q)),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                  children: [
                    for (final p in list)
                      PostTile(
                        post: p,
                        selectable: _selectMode && p.status != PostStatus.publishing,
                        selected: _selectedIds.contains(p.id),
                        onSelectedChanged: (sel) => _toggleSelect(p.id, sel),
                        onLongPress: p.status == PostStatus.publishing
                            ? null
                            : () => setState(() {
                                  _selectMode = true;
                                  _selectedIds.add(p.id);
                                }),
                        onDelete: p.status == PostStatus.publishing
                            ? null
                            : () => _deleteSinglePost(q, p),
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
