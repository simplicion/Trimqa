import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/services/active_tasks_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_provider.dart';
import '../../core/util/json.dart';
import '../../core/widgets/ai_brand_icon.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../core/widgets/sync_indicator.dart';
import '../../core/widgets/universal_skeleton.dart';
import '../../data/models/platform.dart';
import '../../data/models/project.dart';
import '../../data/models/social_account.dart';
import '../../data/models/social_post.dart';
import '../auth/auth_provider.dart';
import '../command_center/channel_analytics_sheet.dart';
import '../common/feature_lock_view.dart';
import '../manager/manager_copilot_sheet.dart';
import '../posts/post_providers.dart';
import '../projects/project_provider.dart';
import '../projects/project_switcher.dart';
import '../shared_content/shared_content_screen.dart';
import '../trend_lab/trend_lab_sheet.dart';
import '../video_agent/models/video_agent_models.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/agent_connect_flow_sheet.dart';
import '../video_agent/widgets/video_agent_settings_screen.dart';
import 'home_upcoming_calendar.dart';

/// One entry per web workspace tab (`/social-projects/:id?tab=`), plus mobile extras.
class ProjectSection {
  const ProjectSection(this.tab, this.label, this.icon);
  final String tab;
  final String label;
  final IconData icon;

  static const all = [
    ProjectSection('engagement', 'Engagement', Icons.bolt_rounded),
    ProjectSection('auto_clipper', 'Auto Clipper', Icons.movie_filter_rounded),
    ProjectSection('shared_content', 'Shared Content', Icons.share_rounded),
  ];

  static ProjectSection? byTab(String tab) =>
      all.where((s) => s.tab == tab).firstOrNull ??
      switch (tab) {
        'content' => const ProjectSection(
          'content',
          'Content',
          Icons.view_list_rounded,
        ),
        'publishing' => const ProjectSection(
          'publishing',
          'Publishing',
          Icons.send_rounded,
        ),
        'brand' => const ProjectSection(
          'brand',
          'Identity',
          Icons.badge_rounded,
        ),
        'accounts' => const ProjectSection(
          'accounts',
          'Social Accounts',
          Icons.hub_rounded,
        ),
        'inbox' => const ProjectSection('inbox', 'Inbox', Icons.forum_rounded),
        _ => null,
      };
}

/// Standard workspace app bar: project switcher, sync badge, account profile & channels sheet.
PreferredSizeWidget workspaceAppBar(
  BuildContext context,
  WidgetRef ref, {
  List<Widget> actions = const [],
}) {
  return AppBar(
    centerTitle: false,
    titleSpacing: 16,
    title: const Align(
      alignment: Alignment.centerLeft,
      child: ProjectSwitcher(),
    ),
    actions: [
      ...actions,
      IconButton(
        icon: Icon(Icons.send_rounded, color: AppTheme.accent),
        tooltip: 'Publishing',
        visualDensity: VisualDensity.compact,
        onPressed: () {
          final p = ref.read(activeProjectProvider).valueOrNull;
          if (p != null) {
            context.push('/projects/${p.id}/publishing');
          } else {
            context.push('/planner');
          }
        },
      ),
      IconButton(
        icon: const AiBrandIcon(size: 26, borderRadius: 8),
        tooltip: 'Trimqa Manager AI',
        visualDensity: VisualDensity.compact,
        onPressed: () {
          final p = ref.read(activeProjectProvider).valueOrNull;
          show180ManagerCopilot(context, projectId: p?.id);
        },
      ),
      const LiveTasksAppBarButton(),
      SyncIndicator(onPressed: () => showProfileAndAccountsSheet(context, ref)),
      Padding(
        padding: const EdgeInsets.only(right: 4),
        child: Consumer(
          builder: (ctx, headerRef, _) {
            final user = headerRef.watch(sessionProvider).valueOrNull?.user;
            final rawName = (user?.name ?? '').trim();
            final rawEmail = (user?.email ?? '').trim();
            final initial = rawName.isNotEmpty
                ? rawName[0].toUpperCase()
                : (rawEmail.isNotEmpty ? rawEmail[0].toUpperCase() : 'U');
            final avatarUrl = user?.imageUrl?.trim() ?? '';
            return Tooltip(
              message: 'Profile & Accounts',
              child: InkWell(
                key: const Key('header.profileAvatar'),
                customBorder: const CircleBorder(),
                onTap: () => showProfileAndAccountsSheet(context, ref),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Theme.of(ctx).colorScheme.primary,
                    ),
                    alignment: Alignment.center,
                    child: avatarUrl.isNotEmpty
                        ? ClipOval(
                            child: Image.network(
                              avatarUrl,
                              cacheWidth: 120,
                              width: 28,
                              height: 28,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Text(
                                initial,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          )
                        : Text(
                            initial,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
      const SizedBox(width: 4),
    ],
  );
}

/// Bottom sheet displaying the logged-in user profile, active plan, guide link,
/// inline theme toggle icons, live sync status, and workspace navigation options.
void showProfileAndAccountsSheet(BuildContext context, WidgetRef ref) {
  showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      return Consumer(
        builder: (_, sheetRef, child) {
          final session = sheetRef.watch(sessionProvider).valueOrNull;
          final project = sheetRef.watch(activeProjectProvider).valueOrNull;
          final socialAccounts =
              project?.socialAccounts ?? const <SocialAccount>[];
          final themeMode = sheetRef.watch(themeModeProvider);
          final isDark =
              themeMode == ThemeMode.dark ||
              (themeMode == ThemeMode.system &&
                  MediaQuery.of(sheetContext).platformBrightness ==
                      Brightness.dark);
          final sheetBg = isDark
              ? const Color(0xFF18181B)
              : const Color(0xFFFFFFFF);
          final sheetText = isDark
              ? const Color(0xFFFAFAFA)
              : const Color(0xFF09090B);
          final sheetSub = isDark
              ? const Color(0xFFA1A1AA)
              : const Color(0xFF52525B);
          final sheetBorder = isDark
              ? const Color(0xFF27272A)
              : const Color(0xFFE4E4E7);
          final sheetChipBg = isDark
              ? const Color(0xFF121214)
              : const Color(0xFFF4F4F5);
          final userName = (session?.user.name ?? '').trim();
          final userEmail = (session?.user.email ?? '').trim();
          final initial = userName.isNotEmpty
              ? userName[0].toUpperCase()
              : (userEmail.isNotEmpty ? userEmail[0].toUpperCase() : 'U');
          final nextMode = isDark ? ThemeMode.light : ThemeMode.dark;

          return Material(
            color: sheetBg,
            shape: RoundedRectangleBorder(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
              side: BorderSide(color: sheetBorder),
            ),
            child: SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: sheetBorder,
                          borderRadius: AppRadius.pillAll,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Profile Header: avatar initial + full user name/email + info + single theme toggle
                    Row(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppTheme.primary,
                          ),
                          alignment: Alignment.center,
                          child:
                              session?.user.imageUrl != null &&
                                  session!.user.imageUrl!.isNotEmpty
                              ? ClipOval(
                                  child: Image.network(
                                    session.user.imageUrl!,
                                    cacheWidth: 240,
                                    width: 48,
                                    height: 48,
                                    fit: BoxFit.cover,
                                    errorBuilder:
                                        (context, error, stackTrace) => Text(
                                          initial,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 19,
                                          ),
                                        ),
                                  ),
                                )
                              : Text(
                                  initial,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 19,
                                  ),
                                ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                userName.isNotEmpty ? userName : 'Account',
                                style: TextStyle(
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w700,
                                  color: sheetText,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (userEmail.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  userEmail,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: sheetSub,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ],
                          ),
                        ),
                        IconButton(
                          key: const Key('profile.moreInfo'),
                          tooltip: 'More Info & Guide',
                          icon: Icon(
                            Icons.info_outline_rounded,
                            size: 21,
                            color: sheetSub,
                          ),
                          onPressed: () {
                            Navigator.of(sheetContext).pop();
                            context.push('/more-info');
                          },
                        ),
                        IconButton(
                          key: const Key('profile.theme.toggle'),
                          tooltip: isDark
                              ? 'Switch to light mode'
                              : 'Switch to dark mode',
                          icon: Icon(
                            isDark
                                ? Icons.light_mode_rounded
                                : Icons.dark_mode_rounded,
                            size: 21,
                            color: isDark ? AppTheme.warning : AppTheme.primary,
                          ),
                          onPressed: () => sheetRef
                              .read(themeModeProvider.notifier)
                              .setThemeMode(nextMode),
                        ),
                      ],
                    ),

                    const SizedBox(height: 14),
                    Divider(color: sheetBorder, height: 1),
                    const SizedBox(height: 10),

                    // Current Creator Plan Card (replaces standalone Settings screen)
                    Builder(
                      builder: (_) {
                        final billing = session?.entitlement.creatorBilling;
                        String planTitle = 'No Active Plan';
                        String badgeText = 'Subscribe';
                        Color badgeColor = AppTheme.warning;
                        String planSub = 'Tap to choose custom days or \$20/mo';
                        if (billing?.hasActiveSubscription == true) {
                          planTitle = 'Monthly Plan';
                          badgeText = billing!.cancelAtPeriodEnd
                              ? 'Cancelled'
                              : '\$20/mo';
                          badgeColor = billing.cancelAtPeriodEnd
                              ? AppTheme.warning
                              : AppTheme.success;
                          final end = billing.subscriptionEndDate;
                          planSub = end != null
                              ? '${billing.cancelAtPeriodEnd ? 'No refund · Ends' : 'Active until'} ${DateFormat.yMMMd().format(end)}'
                              : 'Active monthly subscription';
                        } else if (billing?.hasActivePass == true) {
                          planTitle = 'Daily Pass';
                          badgeText = '${billing!.passDaysRemaining}d left';
                          badgeColor = billing.cancelAtPeriodEnd
                              ? AppTheme.warning
                              : AppTheme.primary;
                          final end = billing.subscriptionEndDate;
                          planSub = end != null
                              ? '${billing.cancelAtPeriodEnd ? 'No refund · Ends' : 'Active until'} ${DateFormat.yMMMd().format(end)}'
                              : '${billing.passDaysRemaining} days remaining';
                        } else if (billing?.isTrial == true &&
                            (billing?.trialDaysRemaining ?? 0) > 0) {
                          planTitle = 'Free Trial';
                          badgeText = '${billing!.trialDaysRemaining}d left';
                          badgeColor = AppTheme.warning;
                          planSub = 'Tap to upgrade or add custom days';
                        }
                        return Material(
                          key: const Key('profile.planTile'),
                          color: Colors.transparent,
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 2,
                            ),
                            leading: Container(
                              width: 38,
                              height: 38,
                              decoration: AppDecorations.iconBadge(
                                badgeColor,
                                radius: 10,
                              ),
                              child: Icon(
                                Icons.workspace_premium_rounded,
                                color: badgeColor,
                                size: 20,
                              ),
                            ),
                            title: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    planTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 14,
                                      color: sheetText,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: AppDecorations.statusBanner(
                                    badgeColor,
                                    radius: 999,
                                  ),
                                  child: Text(
                                    badgeText,
                                    style: TextStyle(
                                      color: badgeColor,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            subtitle: Text(
                              planSub,
                              style: TextStyle(fontSize: 11.5, color: sheetSub),
                            ),
                            trailing: Icon(
                              Icons.chevron_right_rounded,
                              size: 20,
                              color: sheetSub,
                            ),
                            onTap: () {
                              Navigator.of(sheetContext).pop();
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const FeatureLockView(),
                                ),
                              );
                            },
                          ),
                        );
                      },
                    ),

                    _VideoConnectionMenuTile(
                      sheetContext: sheetContext,
                      sheetText: sheetText,
                      sheetSub: sheetSub,
                      sheetBorder: sheetBorder,
                      sheetChipBg: sheetChipBg,
                    ),

                    if (project != null) ...[
                      Material(
                        color: Colors.transparent,
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          leading: Container(
                            width: 38,
                            height: 38,
                            decoration: AppDecorations.iconBadge(
                              AppTheme.primary,
                              radius: 10,
                            ),
                            child: Icon(
                              Icons.hub_rounded,
                              color: AppTheme.primary,
                              size: 20,
                            ),
                          ),
                          title: Text(
                            'Social Accounts',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                              color: sheetText,
                            ),
                          ),
                          subtitle: Text(
                            '${socialAccounts.length} ${socialAccounts.length == 1 ? 'social account' : 'social accounts'} connected',
                            style: TextStyle(fontSize: 11.5, color: sheetSub),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: AppDecorations.card(
                                  color: sheetChipBg,
                                  radius: 999,
                                ),
                                child: Text(
                                  '${socialAccounts.length}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: sheetText,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 20,
                                color: sheetSub,
                              ),
                            ],
                          ),
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            context.push('/projects/${project.id}/accounts');
                          },
                        ),
                      ),
                      _ProfileSheetTile(
                        icon: Icons.badge_rounded,
                        iconColor: AppTheme.accentBlue,
                        title: 'Identity',
                        subtitle:
                            'Brand voice, tone & identity guidelines for ${project.name}',
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          context.push('/projects/${project.id}/brand');
                        },
                      ),
                      _ProfileSheetTile(
                        icon: Icons.auto_mode_rounded,
                        iconColor: AppTheme.success,
                        title: 'Auto-Post Carousels & Text',
                        subtitle: 'Schedule automatic carousel & text posting on IG, FB & LinkedIn',
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          context.push('/projects/${project.id}/auto-publish');
                        },
                      ),
                    ],
                    const SizedBox(height: 8),
                    const InlineSyncStatusSection(),
                    const SizedBox(height: 10),
                    _ProfileSheetTile(
                      icon: Icons.logout_rounded,
                      iconColor: AppTheme.error,
                      title: 'Sign out',
                      titleColor: AppTheme.error,
                      subtitle: '',
                      onTap: () async {
                        final notifier = ref.read(sessionProvider.notifier);
                        Navigator.of(sheetContext).pop();
                        final ok = await confirm(
                          context,
                          title: 'Sign out?',
                          message: 'Queued offline changes stay on this device until you sign back in.',
                          action: 'Sign out',
                        );
                        if (ok) await notifier.logout();
                      },
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

class _ProfileSheetTile extends StatelessWidget {
  const _ProfileSheetTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.titleColor,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Color? titleColor;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        leading: Container(
          width: 38,
          height: 38,
          decoration: AppDecorations.iconBadge(iconColor, radius: 10),
          child: Icon(icon, color: iconColor, size: 20),
        ),
        title: Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 14,
            color: titleColor ?? cs.onSurface,
          ),
        ),
        subtitle: subtitle.isEmpty
            ? null
            : Text(
                subtitle,
                style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
              ),
        trailing: Icon(
          Icons.chevron_right_rounded,
          size: 20,
          color: cs.onSurfaceVariant,
        ),
        onTap: onTap,
      ),
    );
  }
}

/// Home tab: the active project's overview (web OverviewTab) and its workspace sections.
class StudioDashboardScreen extends ConsumerWidget {
  const StudioDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(activeProjectProvider);
    return Scaffold(
      appBar: workspaceAppBar(context, ref),
      body: active.when(
        // Page load: a skeleton, not a spinner (ui-architecture §5).
        loading: () => SingleChildScrollView(
          padding: EdgeInsets.all(16),
          child: UniversalSkeleton(type: SkeletonType.projects),
        ),
        error: (e, _) => ErrorView(
          error: e,
          onRetry: () => ref.invalidate(allProjectsProvider),
        ),
        data: (project) => project == null
            ? EmptyView(
                icon: Icons.business_center_rounded,
                title: 'Create your first project',
                message: 'A project holds one client or brand: its identity, channels, calendar, posts, reviews and inbox.',
                actionLabel: 'New project',
                onAction: () => context.push('/projects/new'),
              )
            : _Overview(project: project),
      ),
      floatingActionButton: active.valueOrNull == null
          ? null
          : FloatingActionButton.extended(
              heroTag: 'home.content',
              onPressed: () => context.push(
                '/projects/${active.valueOrNull!.id}/content',
              ),
              icon: const Icon(Icons.view_list_rounded),
              label: const Text('Content'),
            ),
    );
  }
}

class _Overview extends ConsumerStatefulWidget {
  const _Overview({required this.project});
  final Project project;

  @override
  ConsumerState<_Overview> createState() => _OverviewState();
}

class _OverviewState extends ConsumerState<_Overview> {
  final _upcomingKey = GlobalKey();

  void _scrollToUpcoming() {
    final ctx = _upcomingKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final project = widget.project;
    final dashboard = ref.watch(projectDashboardProvider(project.id));
    final activity = ref.watch(projectActivityProvider(project.id));

    final now = DateTime.now();

    return RefreshIndicator(
      onRefresh: () async {
        ref.refreshProjectData(project.id);
        ref.invalidate(projectPostsProvider);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
        children: [
          // Horizontally scrollable workspace tools (zero top spacer or redundant Workspace label).
          SizedBox(
            height: 82,
            child: ListView(
              key: const Key('workspace-tiles'),
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              children: [
                _WorkspaceTile(
                  icon: Icons.local_fire_department_rounded,
                  label: 'Trend Lab',
                  color: AppTheme.accent,
                  isNew: true,
                  onTap: () =>
                      showTrendLabSheet(context, projectId: project.id),
                ),
                for (final s in ProjectSection.all)
                  _WorkspaceTile(
                    icon: s.icon,
                    label: s.label,
                    color: s.tab == 'auto_clipper'
                        ? AppTheme.accent
                        : AppTheme.primary,
                    badgeCount: s.tab == 'shared_content'
                        ? (ref
                                  .watch(
                                    sharedContentBadgeCountProvider(project.id),
                                  )
                                  .valueOrNull ??
                              0)
                        : 0,
                    onTap: () =>
                        context.push('/projects/${project.id}/${s.tab}'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          dashboard.when(
            loading: () =>
                Padding(padding: EdgeInsets.all(32), child: LoadingView()),
            error: (e, _) => ErrorView(
              error: e,
              compact: true,
              onRetry: () =>
                  ref.invalidate(projectDashboardProvider(project.id)),
            ),
            data: (d) {
              final scheduledThisWeek = d.metric('postsScheduledThisWeek');
              final scheduledThisMonth =
                  d.metrics['postsScheduledThisMonth'] ??
                  project.metrics.scheduledPosts;
              final postedThisMonth = d.metric('postsPublishedThisMonth');
              final filteredAttention = d.attentionItems
                  .where(
                    (item) =>
                        item.type != 'approval_required' &&
                        item.type != 'overdue_task' &&
                        item.type != 'unread_inbox' &&
                        !item.type.toLowerCase().contains('approval') &&
                        !item.type.toLowerCase().contains('overdue') &&
                        !item.type.toLowerCase().contains('unread') &&
                        !item.title.toLowerCase().contains('inquir'),
                  )
                  .toList();

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (filteredAttention.isNotEmpty) ...[
                    SectionHeader('Action required'),
                    for (final item in filteredAttention)
                      Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: SectionCard(
                          borderColor: item.priority == 'high'
                              ? AppTheme.error.withValues(alpha: 0.5)
                              : null,
                          child: Row(
                            children: [
                              Icon(
                                _attentionIcon(item.type),
                                color: item.priority == 'high'
                                    ? AppTheme.error
                                    : AppTheme.warning,
                              ),
                              SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.title,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (item.description != null &&
                                        item.description!.trim().isNotEmpty)
                                      Text(
                                        item.description!,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium,
                                      ),
                                  ],
                                ),
                              ),
                              if (item.targetTab != null)
                                TextButton(
                                  onPressed: () => context.push(
                                    '/projects/${project.id}/${item.targetTab}',
                                  ),
                                  child: Text('Resolve'),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],

                  SectionHeader('Performance & Momentum'),

                  // 1. MTD Cross-Platform Reach & Views Card (Hero Growth Card)
                  _buildCrossPlatformViewsCard(context, ref, project, now),
                  const SizedBox(height: 10),

                  // 2. Streamlined Monthly Cadence & Momentum Row (Posted MTD vs Scheduled Queue)
                  Row(
                    children: [
                      Expanded(
                        child: SectionCard(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Icon(
                                    Icons.rocket_launch_rounded,
                                    color: AppTheme.success,
                                    size: 20,
                                  ),
                                  Text(
                                    '$postedThisMonth',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Posted this month',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${d.metric('postsDraftCount')} drafts · Delivered MTD',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: AppTheme.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SectionCard(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          onTap: _scrollToUpcoming,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Icon(
                                    Icons.calendar_month_rounded,
                                    color: AppTheme.accent,
                                    size: 20,
                                  ),
                                  Text(
                                    '$scheduledThisMonth',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Scheduled & Runway',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                (scheduledThisMonth == 0 &&
                                        scheduledThisWeek == 0 &&
                                        postedThisMonth == 0)
                                    ? 'No posts queued yet'
                                    : 'This week: $scheduledThisWeek queued',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: AppTheme.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  // Cadence Velocity Progress
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: AppDecorations.card(
                      color: AppTheme.surfaceElevated,
                      borderColor: AppTheme.borderSubtle,
                      radius: 10,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.trending_up_rounded,
                          size: 14,
                          color: AppTheme.accent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '$postedThisMonth delivered · $scheduledThisMonth in queue',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textSecondary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          '${((postedThisMonth + scheduledThisMonth) == 0 ? 0 : (postedThisMonth / (postedThisMonth + scheduledThisMonth) * 100)).toInt()}% delivered',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),

                  // 3. AI-Managed Milestones Box (Max 3 Active, directly below Cadence strip)
                  _buildMilestonesBox(context, ref, project),
                  const SizedBox(height: 10),

                  // 4. Leads Capture Card -> Dedicated Leads Screen
                  _buildLeadsCard(context, ref, project),
                  const SizedBox(height: 10),

                  // 5. Upcoming Content Section (inline month calendar + next 3 upcoming posts only)
                  SectionHeader(
                    'Upcoming content',
                    trailing: TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: () => context.push('/projects/${project.id}/auto-publish'),
                      icon: Icon(Icons.auto_mode_rounded, size: 15, color: AppTheme.success),
                      label: Text('Auto-Post', style: TextStyle(fontSize: 11.5, color: AppTheme.success, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  HomeUpcomingCalendar(
                    key: _upcomingKey,
                    projectId: project.id,
                    dashboardUpcoming: d.upcomingContent,
                    spotlightBuilder: (post) =>
                        _buildNextDropSpotlightCard(context, post),
                  ),
                ],
              );
            },
          ),
          SectionHeader('Recent activity'),
          activity.when(
            loading: () =>
                Padding(padding: EdgeInsets.all(16), child: LoadingView()),
            error: (e, _) => ErrorView(
              error: e,
              compact: true,
              onRetry: () =>
                  ref.invalidate(projectActivityProvider(project.id)),
            ),
            data: (items) => items.isEmpty
                ? SectionCard(child: Text('No activity yet.'))
                : SectionCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (final a in items)
                          ListTile(
                            dense: true,
                            leading: Icon(
                              a.type == 'task'
                                  ? Icons.assignment_rounded
                                  : a.type == 'approval'
                                  ? Icons.verified_rounded
                                  : Icons.article_rounded,
                              color: AppTheme.textSecondary,
                            ),
                            title: Text(a.title),
                            subtitle: Text(
                              [
                                a.action,
                                a.description,
                              ].whereType<String>().join(' · '),
                            ),
                            trailing: Text(
                              timeAgo(a.timestamp),
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildMilestonesBox(
    BuildContext context,
    WidgetRef ref,
    Project project,
  ) {
    final milestones =
        ref.watch(projectMilestonesProvider(project.id)).valueOrNull ??
        const [];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: AppDecorations.card(
        color: AppTheme.surfaceElevated,
        borderColor: AppTheme.borderSubtle,
        radius: AppRadius.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.flag_rounded, size: 17, color: AppTheme.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        'Milestones',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${milestones.length}/3',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppTheme.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () =>
                    show180ManagerCopilot(context, projectId: project.id),
                child: Text(
                  milestones.isEmpty ? 'Set via AI' : 'Manage',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primary,
                  ),
                ),
              ),
            ],
          ),
          if (milestones.isEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'No active milestones. Command Trimqa Manager AI to set up to 3 goals (e.g. "30 videos in a month, 1 video per day").',
              style: TextStyle(
                fontSize: 11.5,
                color: AppTheme.textSecondary,
                height: 1.35,
              ),
            ),
          ] else ...[
            const SizedBox(height: 8),
            for (final m in milestones.take(3)) ...[
              Builder(
                builder: (_) {
                  final title = '${m['title'] ?? 'Milestone'}';
                  final current = (m['currentCount'] as num?)?.toInt() ?? 0;
                  final target = ((m['targetCount'] as num?)?.toInt() ?? 1)
                      .clamp(1, 999999);
                  final unit = '${m['unit'] ?? 'videos'}';
                  final cadence = m['cadence'] as String?;
                  final pct = (current / target).clamp(0.0, 1.0);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '$current / $target $unit',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primary,
                              ),
                            ),
                          ],
                        ),
                        if (cadence != null && cadence.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            cadence,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                        const SizedBox(height: 5),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: pct,
                            minHeight: 5,
                            backgroundColor: AppTheme.surface,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              pct >= 1.0 ? AppTheme.success : AppTheme.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildLeadsCard(BuildContext context, WidgetRef ref, Project project) {
    final leads =
        ref.watch(projectLeadsProvider(project.id)).valueOrNull ?? const [];
    final latest = leads.firstOrNull;
    return SectionCard(
      padding: const EdgeInsets.all(14),
      onTap: () => context.push('/projects/${project.id}/leads'),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: AppDecorations.iconBadge(AppTheme.success, radius: 10),
            child: Icon(
              Icons.person_pin_rounded,
              color: AppTheme.success,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Leads Captured',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  latest == null
                      ? 'Tap to view customer contact leads & inquiries'
                      : 'Latest: ${latest['handle'] ?? latest['name'] ?? 'Lead'} · ${latest['email'] ?? latest['phone'] ?? latest['need'] ?? 'View details'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: AppDecorations.statusBanner(
              AppTheme.success,
              radius: 999,
            ),
            child: Text(
              '${leads.length}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: AppTheme.success,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Icon(
            Icons.chevron_right_rounded,
            size: 18,
            color: AppTheme.textMuted,
          ),
        ],
      ),
    );
  }

  Widget _buildCrossPlatformViewsCard(
    BuildContext context,
    WidgetRef ref,
    Project project,
    DateTime now,
  ) {
    final summariesAsync = ref.watch(
      projectPlatformSummariesProvider(project.id),
    );
    final metricsAsync = ref.watch(projectLiveMetricsProvider(project.id));
    final accounts = project.socialAccounts;

    final liveViewsByPlat = <String, num>{};
    for (final m
        in metricsAsync.valueOrNull ?? const <Map<String, dynamic>>[]) {
      final p = (m['platform'] as String? ?? '').toLowerCase();
      final v = (m['views'] as num?) ?? (m['reach'] as num?) ?? 0;
      if (p.isNotEmpty) liveViewsByPlat[p] = (liveViewsByPlat[p] ?? 0) + v;
    }

    final summaries = summariesAsync.valueOrNull ?? const <Json>[];
    final summaryByPlat = <String, Json>{
      for (final s in summaries) jStrOr(s['platform'], '').toLowerCase(): s,
    };

    const ordered = [
      SocialPlatform.youtube,
      SocialPlatform.facebook,
      SocialPlatform.instagram,
      SocialPlatform.linkedin,
    ];

    // All 4 platforms side-by-side in ONE non-scrollable equal-width row.
    return Row(
      children: [
        for (var i = 0; i < ordered.length; i++) ...[
          Expanded(
            child: _CompactPlatformCard(
              platform: ordered[i],
              summary: summaryByPlat[ordered[i].id],
              fallbackViews: liveViewsByPlat[ordered[i].id] ?? 0,
              connected: summaryByPlat[ordered[i].id] != null
                  ? jBool(summaryByPlat[ordered[i].id]!['connected'])
                  : accounts.any((a) => a.platform == ordered[i] && a.isActive),
              loading: summariesAsync.isLoading && summaryByPlat.isEmpty,
              onTapCard: () => showChannelAnalyticsSheet(
                context,
                platform: ordered[i].id,
                projectId: project.id,
                projectName: project.name,
              ),
            ),
          ),
          if (i < ordered.length - 1) const SizedBox(width: 6),
        ],
      ],
    );
  }

  Widget _buildNextDropSpotlightCard(BuildContext context, SocialPost post) {
    return SectionCard(
      padding: const EdgeInsets.all(14),
      borderColor: AppTheme.accent.withValues(alpha: 0.35),
      onTap: () => context.push('/posts/${post.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: AppDecorations.statusBanner(
                  AppTheme.accent,
                  radius: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.bolt_rounded, size: 12, color: AppTheme.accent),
                    const SizedBox(width: 2),
                    Text(
                      'NEXT DROP',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.accent,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  fmtDateTime(post.scheduledFor),
                  style: TextStyle(
                    fontSize: 11,
                    color: AppTheme.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final p in post.platforms.take(3))
                    Padding(
                      padding: const EdgeInsets.only(left: 3),
                      child: Icon(p.icon, size: 13, color: p.color),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            post.displayTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
          ),
          if (post.hook != null &&
              post.hook!.trim().isNotEmpty &&
              post.hook != post.displayTitle) ...[
            const SizedBox(height: 4),
            Text(
              'Hook: "${post.hook}"',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontStyle: FontStyle.italic,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  static IconData _attentionIcon(String type) => switch (type) {
    'approval_required' => Icons.verified_rounded,
    'publishing_failed' => Icons.report_rounded,
    'overdue_task' => Icons.alarm_rounded,
    'unread_inbox' => Icons.mark_chat_unread_rounded,
    'reauth_needed' => Icons.link_off_rounded,
    _ => Icons.info_rounded,
  };
}

class _CompactPlatformCard extends StatelessWidget {
  const _CompactPlatformCard({
    required this.platform,
    required this.summary,
    required this.fallbackViews,
    required this.connected,
    required this.loading,
    required this.onTapCard,
  });

  final SocialPlatform platform;
  final Json? summary;
  final num fallbackViews;
  final bool connected;
  final bool loading;
  final VoidCallback onTapCard;

  String _shortName() => switch (platform) {
    SocialPlatform.youtube => 'YouTube',
    SocialPlatform.facebook => 'Facebook',
    SocialPlatform.instagram => 'Instagram',
    SocialPlatform.linkedin => 'LinkedIn',
    _ => platform.label,
  };

  String _lastAge(DateTime? dt) {
    if (dt == null) return '—';
    final diff = DateTime.now().difference(dt);
    if (diff.inDays >= 30) return '${(diff.inDays / 30).floor()}mo ago';
    if (diff.inDays >= 1) return '${diff.inDays}d ago';
    if (diff.inHours >= 1) return '${diff.inHours}h ago';
    return 'Today';
  }

  @override
  Widget build(BuildContext context) {
    final views = jInt(summary?['totalViews']) ?? fallbackViews;
    final uploaded = jInt(summary?['totalVideosUploaded']) ?? 0;
    final engRate = (summary?['engagementRate'] as num?)?.toDouble() ?? 0.0;
    final latest = summary?['latestVideo'] is Map
        ? jMap(summary!['latestVideo'])
        : null;
    final latestDate = latest == null ? null : jDate(latest['publishedAt']);

    return SectionCard(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      borderColor: connected
          ? platform.color.withValues(alpha: 0.4)
          : AppTheme.borderSubtle,
      onTap: onTapCard,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PlatformBrandIcon(platform: platform, size: 20),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              _shortName(),
              maxLines: 1,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 10.5,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              loading ? '…' : _formatCompact(views),
              maxLines: 1,
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 14,
                color: connected ? AppTheme.textPrimary : AppTheme.textMuted,
              ),
            ),
          ),
          Text(
            'views',
            style: TextStyle(
              fontSize: 8.5,
              color: AppTheme.textMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '$uploaded ${uploaded == 1 ? 'post' : 'posts'}',
              style: TextStyle(
                fontSize: 9.5,
                color: AppTheme.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              engRate > 0
                  ? '${engRate.toStringAsFixed(1)}% ER'
                  : _lastAge(latestDate),
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w700,
                color: engRate > 0 ? AppTheme.success : AppTheme.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _formatCompact(num number) {
  if (number >= 1000000) {
    final v = number / 1000000;
    return '${v.toStringAsFixed(v >= 10 ? 0 : 1)}M';
  }
  if (number >= 1000) {
    final v = number / 1000;
    return '${v.toStringAsFixed(v >= 10 ? 0 : 1)}K';
  }
  return NumberFormat.decimalPattern().format(number);
}

/// Compact post row used across the app.
class PostTile extends StatelessWidget {
  const PostTile({super.key, required this.post, this.trailing});
  final SocialPost post;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: 8),
    child: SectionCard(
      padding: EdgeInsets.all(12),
      onTap: () => context.push('/posts/${post.id}'),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 40,
            decoration: BoxDecoration(
              color: post.status.color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  post.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 4),
                Row(children: [
                  for (final p in post.platforms) Padding(padding: EdgeInsets.only(right: 4), child: Icon(p.icon, size: 14, color: p.color)),
                  if (post.isAutoGenerated) ...[
                    Container(
                      margin: const EdgeInsets.only(right: 5),
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: (post.isAutoPosted ? AppTheme.success : AppTheme.primary).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        post.isAutoPosted ? 'AUTO-POSTED' : 'AUTO',
                        style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          color: post.isAutoPosted ? AppTheme.success : AppTheme.primary,
                        ),
                      ),
                    ),
                  ],
                  Flexible(
                    child: Text(
                      '${post.status.label} · ${fmtDateTime(post.scheduledFor)}${post.versionNumber > 1 ? ' · v${post.versionNumber}' : ''}',
                      style: Theme.of(context).textTheme.labelSmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        ?trailing,
      ],
      ),
    ),
  );
}

/// Fixed-width workspace tile for the scrollable home row.
class _WorkspaceTile extends StatelessWidget {
  const _WorkspaceTile({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.isNew = false,
    this.badgeCount = 0,
  });
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final bool isNew;
  final int badgeCount;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: SizedBox(
      width: 76,
      child: SectionCard(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        borderColor: isNew ? color.withValues(alpha: 0.6) : null,
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            if (badgeCount > 0)
              Positioned(
                right: 2,
                top: -2,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.primary,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    badgeCount > 99 ? '99+' : '$badgeCount',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      height: 1.1,
                    ),
                  ),
                ],
              ),
            ),
            if (isNew)
              Positioned(
                top: -2,
                right: -2,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _VideoConnectionMenuTile extends ConsumerStatefulWidget {
  const _VideoConnectionMenuTile({
    required this.sheetContext,
    required this.sheetText,
    required this.sheetSub,
    required this.sheetBorder,
    required this.sheetChipBg,
  });

  final BuildContext sheetContext;
  final Color sheetText;
  final Color sheetSub;
  final Color sheetBorder;
  final Color sheetChipBg;

  @override
  ConsumerState<_VideoConnectionMenuTile> createState() => _VideoConnectionMenuTileState();
}

class _VideoConnectionMenuTileState extends ConsumerState<_VideoConnectionMenuTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final accountsSnap = ref.watch(videoAgentAccountsProvider).valueOrNull;
    final agy = accountsSnap?.accountFor(VideoAgentProvider.antigravity);
    final claude = accountsSnap?.accountFor(VideoAgentProvider.claudeCode);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          key: const Key('profile.videoAgentTile'),
          color: Colors.transparent,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            leading: Container(
              width: 38,
              height: 38,
              decoration: AppDecorations.iconBadge(AppTheme.primary, radius: 10),
              child: Icon(Icons.auto_awesome_motion_rounded, color: AppTheme.primary, size: 20),
            ),
            title: Text(
              '2D Video Connection',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: widget.sheetText),
            ),
            subtitle: Text(
              'Claude Code & Google Antigravity',
              style: TextStyle(fontSize: 11.5, color: widget.sheetSub),
            ),
            trailing: Icon(
              _expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
              size: 22,
              color: widget.sheetSub,
            ),
            onTap: () => setState(() => _expanded = !_expanded),
          ),
        ),
        if (_expanded)
          Container(
            margin: const EdgeInsets.fromLTRB(4, 2, 4, 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: widget.sheetChipBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: widget.sheetBorder),
            ),
            child: Column(
              children: [
                _ProviderQuickConnectRow(
                  label: 'Google Antigravity',
                  connected: agy?.connected == true,
                  detail: agy?.connected == true ? (agy?.accountLabel ?? 'Connected') : 'Sign in with Google',
                  accent: AppTheme.primary,
                  icon: Icons.rocket_launch_rounded,
                  textColor: widget.sheetText,
                  subColor: widget.sheetSub,
                  onTap: () async {
                    final linked = await AgentConnectFlowSheet.show(
                      context,
                      provider: VideoAgentProvider.antigravity,
                    );
                    if (linked == true) ref.invalidate(videoAgentAccountsProvider);
                  },
                ),
                Divider(color: widget.sheetBorder, height: 14),
                _ProviderQuickConnectRow(
                  label: 'Claude Code',
                  connected: claude?.connected == true,
                  detail: claude?.connected == true ? (claude?.accountLabel ?? 'Connected') : 'Sign in with Claude',
                  accent: const Color(0xFFD97757),
                  icon: Icons.terminal_rounded,
                  textColor: widget.sheetText,
                  subColor: widget.sheetSub,
                  onTap: () async {
                    final linked = await AgentConnectFlowSheet.show(
                      context,
                      provider: VideoAgentProvider.claudeCode,
                    );
                    if (linked == true) ref.invalidate(videoAgentAccountsProvider);
                  },
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    onPressed: () {
                      Navigator.of(widget.sheetContext).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const VideoAgentSettingsScreen()),
                      );
                    },
                    icon: Icon(Icons.bar_chart_rounded, size: 17, color: AppTheme.primary),
                    label: Text(
                      'Credits, Usage & Render History',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.primary),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ProviderQuickConnectRow extends StatelessWidget {
  const _ProviderQuickConnectRow({
    required this.label,
    required this.connected,
    required this.detail,
    required this.accent,
    required this.icon,
    required this.textColor,
    required this.subColor,
    required this.onTap,
  });

  final String label;
  final bool connected;
  final String detail;
  final Color accent;
  final IconData icon;
  final Color textColor;
  final Color subColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          children: [
            Icon(icon, color: accent, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: textColor)),
                  Text(detail, style: TextStyle(fontSize: 11.5, color: subColor), maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: (connected ? AppTheme.success : accent).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                connected ? 'Switch / Linked' : 'Sign In',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: connected ? AppTheme.success : accent,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

