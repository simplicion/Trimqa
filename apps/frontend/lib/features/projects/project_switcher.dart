import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/billing/plan_access_guard.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/project.dart';
import 'new_project_sheets.dart';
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
                      leading: Icon(
                        p.isBillingPaused ? Icons.pause_circle_filled_rounded : Icons.folder_rounded,
                        size: 18,
                        color: p.isBillingPaused
                            ? AppTheme.warning
                            : (p.id == activeId ? AppTheme.primary : AppTheme.textMuted),
                      ),
                      title: Row(
                        children: [
                          Expanded(child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                          if (p.isBillingPaused)
                            Container(
                              margin: const EdgeInsets.only(left: 6),
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.warning.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Paused',
                                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTheme.warning),
                              ),
                            ),
                        ],
                      ),
                      subtitle: Text(
                        p.isBillingPaused
                            ? 'Paused · Tap Pay on Subscription page (₹$kExtraProjectPriceInr/mo)'
                            : '${p.socialAccounts.length} social accounts · ${p.metrics.scheduledPosts} scheduled',
                      ),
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
                        if (p.needsSetupCompletion) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (context.mounted) {
                              ProjectSetupCompletionSheet.ensureShownIfNeeded(
                                context,
                                ref,
                                p,
                              );
                            }
                          });
                        }
                      },
                    ),
                ]),
              ),
            ),
            Builder(
              builder: (_) {
                final count = projects.valueOrNull?.length ?? 0;
                final billing = watchCreatorBilling(ref);
                final includedLimit = billing?.effectiveIncludedProjects ?? 1;
                final canAddExtra = hasPlanFeature(ref, 'extra_projects');
                final atLimit = count >= includedLimit;
                final label = !atLimit
                    ? 'New project'
                    : (canAddExtra
                        ? 'Add Extra Project (₹$kExtraProjectPriceInr/mo)'
                        : 'Upgrade to Pro for 2 Projects');
                return ListTile(
                  leading: Icon(
                    atLimit && !canAddExtra
                        ? Icons.lock_outline_rounded
                        : Icons.add_circle_outline_rounded,
                    color: AppTheme.primary,
                  ),
                  title: Text(label),
                  onTap: () async {
                    if (atLimit && !canAddExtra) {
                      Navigator.pop(ctx);
                      await guardPlanFeature(
                        context,
                        ref,
                        featureKey: 'extra_projects',
                        title: '1 Project Included on Starter',
                        message:
                            'Starter includes 1 project. Upgrade to Pro (₹1,499/mo) for 2 isolated projects + 80 AI videos/mo.',
                        recommendedPlanId: 'pro_1500',
                      );
                      return;
                    }
                    Navigator.pop(ctx);
                    ProjectCreationSheetFlow.show(context, ref);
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
