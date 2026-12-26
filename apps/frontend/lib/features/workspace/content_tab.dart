import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/project.dart';
import '../../data/models/social_post.dart';
import '../dashboard/studio_dashboard_screen.dart';
import '../posts/post_providers.dart';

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

  Widget _buildContentView(
    BuildContext context,
    PostQuery q,
    AsyncValue<List<SocialPost>> posts,
  ) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
          child: TextField(
            onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
            decoration: fieldDecoration('Search content', suffix: const Icon(Icons.search_rounded)),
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
                  children: [for (final p in list) PostTile(post: p)],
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
                for (final p in label == 'Published' ? items.reversed.take(10) : items) PostTile(post: p),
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
