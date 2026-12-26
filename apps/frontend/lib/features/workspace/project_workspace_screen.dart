import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/widgets/ai_brand_icon.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/sync_indicator.dart';
import '../../data/models/project.dart';
import '../dashboard/studio_dashboard_screen.dart';
import '../inbox/inbox_screen.dart';
import '../projects/project_provider.dart';
import '../manager/manager_copilot_sheet.dart';
import 'accounts_tab.dart';
import 'brand_tab.dart';
import 'content_tab.dart';
import 'engagement_tab.dart';
import '../studio/auto_clipper_sheet.dart';
import '../shared_content/shared_content_screen.dart';

/// `/projects/:id/:tab`: one section of a project's workspace (web `/social-projects/:id?tab=`).
class ProjectWorkspaceScreen extends ConsumerWidget {
  const ProjectWorkspaceScreen({
    super.key,
    required this.projectId,
    required this.tab,
    this.query = const {},
  });
  final String projectId;
  final String tab;
  final Map<String, String> query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final section = ProjectSection.byTab(tab);
    final detail = ref.watch(projectDetailProvider(projectId));
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(section?.label ?? 'Project'),
            if (detail.valueOrNull != null)
              Text(
                detail.valueOrNull!.project.name,
                style: Theme.of(context).textTheme.labelSmall,
              ),
          ],
        ),
        actions: [
          IconButton(
            icon: const AiBrandIcon(size: 26, borderRadius: 8),
            tooltip: 'Trimqa Manager AI',
            onPressed: () =>
                show180ManagerCopilot(context, projectId: projectId),
          ),
          SyncIndicator(),
        ],
      ),
      body: section == null
          ? EmptyView(
              icon: Icons.help_outline_rounded,
              title: 'Unknown section "$tab"',
            )
          : AsyncBody<ProjectDetail>(
              value: detail,
              onRetry: () => ref.invalidate(projectDetailProvider(projectId)),
              builder: (d) => _tabBody(d),
            ),
      floatingActionButton: (tab == 'content' || tab == 'publishing') && detail.valueOrNull != null
          ? FloatingActionButton.extended(
              heroTag: 'content.create',
              onPressed: () => context.push(
                '/posts/new?projectId=${detail.valueOrNull!.project.id}',
              ),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Create content'),
            )
          : null,
    );
  }

  Widget _tabBody(ProjectDetail d) => switch (tab) {
    'content' => ContentTab(project: d.project),
    'publishing' => ContentTab(project: d.project, initialSection: ContentSection.publishing),
    'inbox' => ConversationList(projectId: d.project.id),
    'engagement' => EngagementTab(project: d.project),
    'brand' => BrandTab(project: d.project),
    'accounts' => AccountsTab(project: d.project),
    'auto_clipper' => const AutoClipperComingSoonView(),
    'shared_content' => SharedContentTab(projectId: d.project.id),
    _ => SizedBox.shrink(),
  };
}
