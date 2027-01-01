import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/billing/plan_access_guard.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/audit_timestamps.dart';
import '../../core/widgets/common.dart';
import '../../data/models/project.dart';
import '../auth/auth_provider.dart';
import 'new_project_sheets.dart';
import 'project_provider.dart';

/// Projects list: search, cards with social account counts, rename & delete actions.
class ProjectsListScreen extends ConsumerStatefulWidget {
  const ProjectsListScreen({super.key});

  @override
  ConsumerState<ProjectsListScreen> createState() => _ProjectsListScreenState();
}

class _ProjectsListScreenState extends ConsumerState<ProjectsListScreen> {
  String _search = '';
  String? _status;
  final _searchCtl = TextEditingController();

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filter = ProjectFilter(search: _search, status: _status);
    final projects = ref.watch(projectListProvider(filter));
    final allProjects = ref.watch(allProjectsProvider).valueOrNull;
    final totalCount = allProjects?.length ?? projects.valueOrNull?.length ?? 0;
    final billing = watchCreatorBilling(ref);
    final includedLimit = billing?.effectiveIncludedProjects ?? 1;
    final canAddExtra = hasPlanFeature(ref, 'extra_projects');
    final unclaimedSlots = billing?.unclaimedExtraSlotsCount ?? 0;
    final atBaseLimit = totalCount >= includedLimit && unclaimedSlots == 0;
    final activeId = ref.watch(activeProjectProvider).valueOrNull?.id;
    return Scaffold(
      appBar: AppBar(
        title: Text('Projects ($totalCount)'),
        actions: [
          TextButton.icon(
            onPressed: () => context.push('/billing'),
            icon: const Icon(Icons.workspace_premium_rounded, size: 17),
            label: const Text('Billing'),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'projects.new',
        onPressed: () async {
          if (atBaseLimit && !canAddExtra) {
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
          ProjectCreationSheetFlow.show(context, ref);
        },
        icon: Icon(atBaseLimit && !canAddExtra ? Icons.lock_outline_rounded : Icons.add_rounded),
        label: Text(
          unclaimedSlots > 0
              ? 'New project ($unclaimedSlots slot${unclaimedSlots == 1 ? '' : 's'} ready)'
              : atBaseLimit
                  ? (canAddExtra
                      ? 'Add Extra Project (₹$kExtraProjectPriceInr)'
                      : 'Upgrade for More Projects')
                  : 'New project',
        ),
      ),
      body: Column(children: [
        if (unclaimedSlots > 0)
          Container(
            key: const Key('projects.unclaimedSlotBanner'),
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppTheme.success.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.success.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                Icon(Icons.check_circle_rounded, color: AppTheme.success, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$unclaimedSlots paid extra project slot${unclaimedSlots == 1 ? '' : 's'} ready — create a new project anytime while valid without paying again.',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.success),
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: TextField(
            controller: _searchCtl,
            textInputAction: TextInputAction.search,
            onSubmitted: (v) => setState(() => _search = v),
            decoration: fieldDecoration('Search projects',
                suffix: IconButton(icon: Icon(Icons.search_rounded), onPressed: () => setState(() => _search = _searchCtl.text))),
          ),
        ),
        Expanded(
          child: AsyncBody<List<Project>>(
            value: projects,
            onRetry: () => ref.invalidate(projectListProvider(filter)),
            isEmpty: (l) => l.isEmpty,
            empty: EmptyView(
              icon: Icons.folder_open_rounded,
              title: _search.isEmpty && _status == null ? 'No projects yet' : 'No matching projects',
              message: 'Create a project for each client or brand you manage.',
              actionLabel: 'New project',
              onAction: () => ProjectCreationSheetFlow.show(context, ref),
            ),
            builder: (list) => RefreshIndicator(
              onRefresh: () async => ref.invalidate(projectListProvider(filter)),
              child: ListView.separated(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 96),
                itemCount: list.length,
                separatorBuilder: (_, _) => SizedBox(height: 10),
                itemBuilder: (_, i) => _ProjectCard(project: list[i], isActive: list[i].id == activeId),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

class _ProjectCard extends ConsumerWidget {
  const _ProjectCard({required this.project, required this.isActive});
  final Project project;
  final bool isActive;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = project.metrics;
    return SectionCard(
      borderColor: isActive ? AppTheme.primary : null,
      onTap: () {
        ref.read(activeProjectIdProvider.notifier).select(project.id);
        context.go('/home');
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(project.name, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          if (project.isBillingPaused)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: GestureDetector(
                onTap: () => context.push('/billing'),
                child: StatusChip(label: 'Paused · Pay ₹$kExtraProjectPriceInr', color: AppTheme.warning),
              ),
            )
          else if (project.needsSetupCompletion)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: StatusChip(
                label: 'Setup step ${project.pendingSetupStep}/3',
                color: AppTheme.warning,
              ),
            )
          else if (isActive)
            Padding(padding: EdgeInsets.only(right: 4), child: StatusChip(label: 'Active', color: AppTheme.primary)),
          PopupMenuButton<String>(
            iconSize: 20,
            onSelected: (action) async {
              if (action == 'rename') {
                final next = await promptText(context, title: 'Rename project', label: 'Project name', initial: project.name, action: 'Save');
                if (next != null && next.trim().isNotEmpty && next.trim() != project.name && context.mounted) {
                  await guarded(context, () => ref.read(socialApiProvider).updateProject(project.id, {'name': next.trim()}));
                  ref.invalidate(allProjectsProvider);
                  ref.invalidate(projectListProvider);
                }
              } else if (action == 'delete') {
                final keepsPaidSlot = project.billingStatus?.slotKind == 'extra' &&
                    project.billingStatus?.isActive == true;
                final password = await _promptPasswordForProjectDelete(
                  context,
                  project.name,
                  keepsPaidSlot: keepsPaidSlot,
                );
                if (password != null && context.mounted) {
                  await guarded(
                    context,
                    () => ref.read(socialApiProvider).deleteProject(project.id, password: password),
                  );
                  if (ref.read(activeProjectIdProvider) == project.id) {
                    await ref.read(activeProjectIdProvider.notifier).select(null);
                  }
                  ref.invalidate(allProjectsProvider);
                  ref.invalidate(projectListProvider);
                  await ref.read(sessionProvider.notifier).refreshEntitlement();
                }
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'rename', child: Text('Rename')),
              PopupMenuItem(value: 'delete', child: Text('Delete project')),
            ],
          ),
        ]),
        SizedBox(height: 4),
        Text(
          (project.description != null && project.description!.trim().isNotEmpty)
              ? project.description!.trim()
              : project.status.label,
          style: Theme.of(context).textTheme.bodyMedium,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        SizedBox(height: 10),
        Row(children: [
          for (final a in project.socialAccounts.take(5))
            Padding(padding: EdgeInsets.only(right: 6), child: Icon(a.platform.icon, size: 16, color: a.needsAttention ? AppTheme.error : a.platform.color)),
          if (project.socialAccounts.isEmpty) Text('No social accounts', style: Theme.of(context).textTheme.labelSmall),
          Spacer(),
          _Count(Icons.event_rounded, m.scheduledPosts, 'scheduled'),
          _Count(Icons.check_circle_outline_rounded, m.publishedPosts, 'published'),
        ]),
        AuditMicroLine(
          padding: const EdgeInsets.only(top: 6),
          fontSize: 10,
          text: buildAuditSummary(
            createdAt: project.createdAt,
            updatedAt: project.updatedAt,
            createdVerb: 'Created',
            updatedVerb: 'Updated',
          ),
        ),
      ]),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count(this.icon, this.value, this.tooltip);
  final IconData icon;
  final int value;
  final String tooltip;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: '$value $tooltip',
        child: Padding(
          padding: EdgeInsets.only(left: 12),
          child: Row(children: [
            Icon(icon, size: 14, color: AppTheme.textSecondary),
            SizedBox(width: 3),
            Text('$value', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
          ]),
        ),
      );
}

Future<String?> _promptPasswordForProjectDelete(
  BuildContext context,
  String projectName, {
  bool keepsPaidSlot = false,
}) {
  final pwdCtl = TextEditingController();
  var obscure = true;
  String? localError;

  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text('Delete $projectName?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'This permanently deletes all videos, files, posts, calendars, automations, and disconnects every social account in "$projectName". Enter your password to confirm.',
              style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
            if (keepsPaidSlot) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.success.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.success.withValues(alpha: 0.35)),
                ),
                child: Text(
                  'Your active ₹$kExtraProjectPriceInr project slot remains unlocked until its expiry date so you can recreate a new project without paying again.',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.success),
                ),
              ),
            ],
            const SizedBox(height: 14),
            TextField(
              key: const Key('projectDelete.passwordInput'),
              controller: pwdCtl,
              obscureText: obscure,
              autofocus: true,
              decoration: fieldDecoration('Account password').copyWith(
                errorText: localError,
                suffixIcon: IconButton(
                  icon: Icon(obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                  onPressed: () => setState(() => obscure = !obscure),
                ),
              ),
              onChanged: (_) {
                if (localError != null) setState(() => localError = null);
              },
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('projectDelete.confirmBtn'),
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              final v = pwdCtl.text;
              if (v.trim().isEmpty) {
                setState(() => localError = 'Password is required');
                return;
              }
              Navigator.of(ctx).pop(v);
            },
            child: const Text('Delete Forever'),
          ),
        ],
      ),
    ),
  );
}
