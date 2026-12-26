import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/project.dart';
import 'project_provider.dart';

/// Persistent project switcher shown in every workspace app bar.
class ProjectSwitcher extends ConsumerWidget {
  const ProjectSwitcher({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(activeProjectProvider);
    final name = active.valueOrNull?.name ?? (active.isLoading ? 'Loading…' : 'Select project');
    return InkWell(
      key: const Key('projectSwitcher'),
      borderRadius: BorderRadius.circular(10),
      onTap: () => showProjectSwitcherSheet(context, ref),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(child: Text(name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          const SizedBox(width: 4),
          Icon(Icons.expand_more_rounded, color: AppTheme.textSecondary),
        ]),
      ),
    );
  }
}

Future<void> _renameProject(BuildContext context, WidgetRef ref, Project p) async {
  final nextName = await promptText(
    context,
    title: 'Rename project',
    label: 'Project name',
    initial: p.name,
    action: 'Save',
  );
  if (nextName == null || nextName.trim().isEmpty || nextName.trim() == p.name || !context.mounted) return;
  final outcome = await guarded(
    context,
    () => ref.read(socialApiProvider).updateProject(p.id, {'name': nextName.trim()}),
  );
  if (!context.mounted || outcome == null) return;
  ref.invalidate(allProjectsProvider);
  ref.invalidate(projectListProvider);
  ref.refreshProjectData(p.id);
  showSuccess(context, 'Project renamed');
}

Future<void> showProjectSwitcherSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    backgroundColor: AppTheme.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => Consumer(builder: (ctx, ref, _) {
      final projects = ref.watch(allProjectsProvider);
      final activeId = ref.watch(activeProjectProvider).valueOrNull?.id;
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(height: 12),
            Container(width: 40, height: 4, decoration: BoxDecoration(color: AppTheme.border, borderRadius: BorderRadius.circular(2))),
            ListTile(
              title: const Text('Projects', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Tap to switch or rename'),
              trailing: TextButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  context.push('/projects');
                },
                child: const Text('Manage'),
              ),
            ),
            Flexible(
              child: projects.when(
                loading: () => const Padding(padding: EdgeInsets.all(24), child: LoadingView()),
                error: (e, _) => ErrorView(error: e, compact: true, onRetry: () => ref.invalidate(allProjectsProvider)),
                data: (list) => ListView(shrinkWrap: true, children: [
                  for (final Project p in list)
                    ListTile(
                      leading: Icon(Icons.folder_rounded, size: 18, color: p.id == activeId ? AppTheme.primary : AppTheme.textMuted),
                      title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${p.socialAccounts.length} social accounts · ${p.metrics.scheduledPosts} scheduled'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Rename project',
                            icon: Icon(Icons.edit_rounded, size: 18, color: AppTheme.textSecondary),
                            onPressed: () => _renameProject(ctx, ref, p),
                          ),
                          if (p.id == activeId) Icon(Icons.check_rounded, color: AppTheme.primary),
                        ],
                      ),
                      onTap: () {
                        ref.read(activeProjectIdProvider.notifier).select(p.id);
                        Navigator.pop(ctx);
                      },
                    ),
                ]),
              ),
            ),
            Builder(
              builder: (_) {
                final atLimit = (projects.valueOrNull?.length ?? 0) >= kMaxProjectsPerUser;
                return ListTile(
                  leading: Icon(
                    atLimit ? Icons.lock_outline_rounded : Icons.add_circle_outline_rounded,
                    color: atLimit ? AppTheme.textMuted : AppTheme.primary,
                  ),
                  title: Text(atLimit ? 'Project limit reached (2/2 max)' : 'New project'),
                  onTap: () {
                    Navigator.pop(ctx);
                    if (atLimit) {
                      showError(context, 'You can create a maximum of $kMaxProjectsPerUser projects per account.');
                      return;
                    }
                    context.push('/projects/new');
                  },
                );
              },
            ),
          ]),
        ),
      );
    }),
  );
}
