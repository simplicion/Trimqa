import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../projects/project_provider.dart';
import 'studio_dashboard_screen.dart';

/// Dedicated screen displaying full Recent Activity for the active project,
/// navigated from the Profile bottom sheet.
class RecentActivityScreen extends ConsumerWidget {
  const RecentActivityScreen({super.key, this.projectId});

  final String? projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeProject = ref.watch(activeProjectProvider).valueOrNull;
    final resolvedProjectId = (projectId != null && projectId!.isNotEmpty)
        ? projectId
        : activeProject?.id;

    if (resolvedProjectId == null || resolvedProjectId.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Recent Activity')),
        body: EmptyView(
          icon: Icons.history_rounded,
          title: 'No active project',
          message: 'Select or create a project to view its recent activity.',
          actionLabel: 'Projects',
          onAction: () => context.push('/projects'),
        ),
      );
    }

    final activityAsync = ref.watch(projectActivityProvider(resolvedProjectId));
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Recent Activity'),
            if (activeProject != null)
              Text(
                activeProject.name,
                style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary, fontWeight: FontWeight.w500),
              ),
          ],
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(projectActivityProvider(resolvedProjectId)),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            activityAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.all(24),
                child: LoadingView(),
              ),
              error: (e, _) => ErrorView(
                error: e,
                compact: true,
                onRetry: () => ref.invalidate(projectActivityProvider(resolvedProjectId)),
              ),
              data: (items) => RecentActivityFeed(items: items),
            ),
          ],
        ),
      ),
    );
  }
}
