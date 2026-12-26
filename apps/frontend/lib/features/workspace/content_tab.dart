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

/// Which sub-view is active inside the unified Content & Publishing screen.
enum ContentSection { all, publishing }

/// Unified Content & Publishing workspace screen:
/// - **Content**: search, status filter chips, and post list.
/// - **Publishing**: live queue grouped by attention needed, active, ready, scheduled, and published.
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
  late ContentSection _section = widget.initialSection;
  PostStatus? _status;
  String _search = '';
  bool _selectMode = false;
  final Set<String> _selectedIds = {};
  bool _deleting = false;

  static final _publishingGroups = [
    ('Needs attention', [PostStatus.failed, PostStatus.partiallyPublished], AppTheme.error),
    ('Publishing now', [PostStatus.publishing], AppTheme.accentBlue),
    ('Ready to publish', [PostStatus.approved, PostStatus.ready], AppTheme.success),
    ('Scheduled', [PostStatus.scheduled], AppTheme.accentBlue),
    ('Published', [PostStatus.published], AppTheme.textSecondary),
  ];

  @override
  void didUpdateWidget(covariant ContentTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSection != widget.initialSection) {
      _section = widget.initialSection;
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = PostQuery(
      projectId: widget.project.id,
      status: _section == ContentSection.all ? _status?.id : null,
    );
    final posts = ref.watch(projectPostsProvider(q));
    final allPosts = posts.valueOrNull ?? const <SocialPost>[];
    final queueCount = allPosts
        .where((p) => _publishingGroups.any((g) => g.$2.contains(p.status)))
        .length;
    final hasAttention =
        allPosts.any((p) => p.status == PostStatus.failed || p.status == PostStatus.partiallyPublished) ||
        widget.project.socialAccounts.any((a) => a.needsAttention);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _SegmentButton(
                    label: 'Content',
                    icon: Icons.view_list_rounded,
                    selected: _section == ContentSection.all,
                    onTap: () => setState(() => _section = ContentSection.all),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _SegmentButton(
                    label: queueCount > 0 ? 'Publishing ($queueCount)' : 'Publishing',
                    icon: Icons.send_rounded,
                    selected: _section == ContentSection.publishing,
                    showAlertDot: hasAttention,
                    onTap: () => setState(() => _section = ContentSection.publishing),
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: _section == ContentSection.all
              ? _buildContentView(context, q, posts)
              : _buildPublishingView(context, q, posts),
        ),
      ],
    );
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

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
                  decoration: fieldDecoration('Search content', suffix: const Icon(Icons.search_rounded)),
                ),
              ),
              if (deletableIds.isNotEmpty) ...[
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  key: const Key('content.selectModeBtn'),
                  tooltip: _selectMode ? 'Cancel selection' : 'Select multiple to delete',
                  onPressed: _deleting
                      ? null
                      : () => setState(() {
                            _selectMode = !_selectMode;
                            if (!_selectMode) _selectedIds.clear();
                          }),
                  icon: Icon(_selectMode ? Icons.close_rounded : Icons.checklist_rounded),
                ),
              ],
            ],
          ),
        ),
        if (_selectMode)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.surfaceElevated,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: Row(
                children: [
                  TextButton(
                    onPressed: _deleting
                        ? null
                        : () => setState(() {
                              if (allSelected) {
                                _selectedIds.removeAll(deletableIds);
                              } else {
                                _selectedIds.addAll(deletableIds);
                              }
                            }),
                    child: Text(allSelected ? 'Deselect All' : 'Select All (${deletableIds.length})'),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const Key('content.bulkDeleteBtn'),
                    onPressed: (_selectedIds.isEmpty || _deleting) ? null : () => _deleteSelectedPosts(q),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.error,
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.delete_outline_rounded, size: 16),
                    label: Text(_deleting ? 'Deleting...' : 'Delete (${_selectedIds.length})'),
                  ),
                ],
              ),
            ),
          ),
        SizedBox(
          height: 52,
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

  Widget _buildPublishingView(
    BuildContext context,
    PostQuery q,
    AsyncValue<List<SocialPost>> posts,
  ) {
    final reauth = widget.project.socialAccounts.where((a) => a.needsAttention).toList();
    return AsyncBody<List<SocialPost>>(
      value: posts,
      onRetry: () => ref.invalidate(projectPostsProvider(q)),
      builder: (all) => RefreshIndicator(
        onRefresh: () async => ref.invalidate(projectPostsProvider(q)),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
          children: [
            if (reauth.isNotEmpty)
              SectionCard(
                borderColor: AppTheme.error.withValues(alpha: 0.5),
                child: Text(
                  '${reauth.map((a) => a.accountName).join(', ')} must be re-authorized before posts to them can publish.',
                ),
              ),
            for (final (label, statuses, color) in _publishingGroups) ...() {
              final items = all.where((p) => statuses.contains(p.status)).toList()
                ..sort(
                  (a, b) => (a.scheduledFor ?? a.updatedAt ?? DateTime(0))
                      .compareTo(b.scheduledFor ?? b.updatedAt ?? DateTime(0)),
                );
              if (items.isEmpty) return const <Widget>[];
              return [
                SectionHeader('$label (${items.length})', trailing: Icon(Icons.circle, size: 10, color: color)),
                for (final p in label == 'Published' ? items.reversed.take(10) : items)
                  PostTile(
                    post: p,
                    onDelete: p.status == PostStatus.publishing
                        ? null
                        : () => _deleteSinglePost(q, p),
                  ),
              ];
            }(),
            if (all.every((p) => !_publishingGroups.any((g) => g.$2.contains(p.status))))
              Padding(
                padding: const EdgeInsets.only(top: 48),
                child: EmptyView(
                  icon: Icons.send_rounded,
                  title: 'Nothing in the publishing queue',
                  message: 'Approved and scheduled posts appear here.',
                  actionLabel: 'Open content',
                  onAction: () => setState(() => _section = ContentSection.all),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.showAlertDot = false,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final bool showAlertDot;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Colors.white : AppTheme.textSecondary;
    return Material(
      color: selected ? AppTheme.primary : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
              if (showAlertDot) ...[
                const SizedBox(width: 5),
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: selected ? Colors.white : AppTheme.error,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
