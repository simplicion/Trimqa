import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_config.dart';
import '../../core/providers.dart';
import '../../core/services/active_tasks_service.dart';
import '../../core/state/optimistic_ui.dart';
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
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/cli_agents_sheet.dart';
import 'home_upcoming_calendar.dart';

/// One entry per web workspace tab (`/social-projects/:id?tab=`), plus mobile extras.
class ProjectSection {
  const ProjectSection(this.tab, this.label, this.icon);
  final String tab;
  final String label;
  final IconData icon;

  static const all = [
    ProjectSection('auto_clipper', 'Auto Clipper', Icons.movie_filter_rounded),
    ProjectSection('shared_content', 'Shared Content', Icons.share_rounded),
  ];

  static ProjectSection? byTab(String tab) =>
      all.where((s) => s.tab == tab).firstOrNull ??
      switch (tab) {
        'content' => const ProjectSection(
          'content',
          'Content & Publishing',
          Icons.view_list_rounded,
        ),
        'publishing' => const ProjectSection(
          'publishing',
          'Content & Publishing',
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
        'engagement' => const ProjectSection(
          'engagement',
          'Engagement',
          Icons.bolt_rounded,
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
        icon: const AiBrandIcon(size: 24),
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
                        String planSub = 'Tap to choose custom days or ₹1,499/mo';
                        if (billing?.hasActiveSubscription == true) {
                          planTitle = 'Monthly Plan';
                          badgeText = billing!.cancelAtPeriodEnd
                              ? 'Cancelled'
                              : '₹1,499/mo';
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
                    ],
                    Consumer(
                      builder: (ctx, tileRef, _) {
                        final cliSnap = tileRef.watch(videoAgentAccountsProvider).valueOrNull;
                        final totalCount = cliSnap?.accounts.length ?? 9;
                        final connectedCount = cliSnap?.accounts.where((a) => a.connected).length ?? 0;
                        final cliSub = cliSnap == null
                            ? 'Connect & search AI engines (Antigravity, Claude, Codex, Kilo, Copilot...)'
                            : (connectedCount == 0
                                ? '0 of $totalCount connected · Tap to link free AI CLI'
                                : '$connectedCount of $totalCount connected · Auto-failover on');
                        return _ProfileSheetTile(
                          key: const Key('profile.configureCliAgents'),
                          icon: Icons.hub_rounded,
                          iconColor: AppTheme.primary,
                          title: 'Configure CLI Agents',
                          subtitle: cliSub,
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            CliAgentsManagerSheet.showManager(context, projectId: project?.id);
                          },
                        );
                      },
                    ),
                    _ProfileSheetTile(
                      icon: Icons.history_rounded,
                      iconColor: AppTheme.accent,
                      title: 'Recent Activity',
                      subtitle: 'Timeline of posts, renders, calendars & updates',
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        final pid = project?.id;
                        context.push(pid != null ? '/activity?projectId=$pid' : '/activity');
                      },
                    ),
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
    super.key,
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
          : _HomeRadialFabMenu(
              projectId: active.valueOrNull!.id,
              sharedBadgeCount: ref
                      .watch(
                        sharedContentBadgeCountProvider(active.valueOrNull!.id),
                      )
                      .valueOrNull ??
                  0,
              onOpenContent: () => context.push(
                '/projects/${active.valueOrNull!.id}/content',
              ),
              onOpenTrendLab: () => showTrendLabSheet(
                context,
                projectId: active.valueOrNull!.id,
              ),
              onOpenSharedContent: () => context.push(
                '/projects/${active.valueOrNull!.id}/shared_content',
              ),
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
    ref.watch(themeModeProvider);
    final project = widget.project;
    final dashboard = ref.watch(projectDashboardProvider(project.id));

    final now = DateTime.now();

    return RefreshIndicator(
      onRefresh: () async {
        ref.refreshProjectData(project.id);
        ref.invalidate(projectPostsProvider);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
        children: [
          if (project.isBillingPaused) ...[
            Container(
              key: const Key('dashboard.pausedProjectBanner'),
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.warning.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.warning.withValues(alpha: 0.5)),
              ),
              child: Row(
                children: [
                  Icon(Icons.pause_circle_filled_rounded, color: AppTheme.warning, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Project is paused until reactivated',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Pay ₹$kExtraProjectPriceInr/month to unlock publishing, AI Studio, and automation for "${project.name}".',
                          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('dashboard.pausedProjectPayBtn'),
                    onPressed: () => context.push('/billing'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.warning,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text('Pay ₹$kExtraProjectPriceInr', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                  ),
                ],
              ),
            ),
          ],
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

                  SectionHeader(
                    'Performance & Momentum',
                    trailing: _buildPerformanceHeaderControls(
                      context,
                      ref,
                      project,
                    ),
                  ),

                  // 1. Adaptive Connected Platform Reach, Followers & Views (or Connect Grid when 0 linked)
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

                  // 3. Single Pinned AI Milestone Box (hidden when user has zero active milestones)
                  _buildMilestonesBox(context, ref, project),

                  // 4. Upcoming Content Section (inline month calendar + next 2 upcoming drops only)
                  const SectionHeader('Upcoming content'),
                  HomeUpcomingCalendar(
                    key: _upcomingKey,
                    projectId: project.id,
                    dashboardUpcoming: d.upcomingContent,
                    spotlightBuilder: (post) =>
                        _buildNextDropSpotlightCard(context, ref, post),
                  ),
                ],
              );
            },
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
    if (milestones.isEmpty) {
      return const SizedBox.shrink();
    }

    final featured =
        milestones.where((m) => m['isPinned'] == true).firstOrNull ??
        milestones.first;
    final title = '${featured['title'] ?? 'Milestone'}';
    final current = (featured['currentCount'] as num?)?.toInt() ?? 0;
    final target =
        ((featured['targetCount'] as num?)?.toInt() ?? 1).clamp(1, 999999);
    final unit = '${featured['unit'] ?? 'videos'}';
    final cadence = featured['cadence'] as String?;
    final pct = (current / target).clamp(0.0, 1.0);
    final isPinned = featured['isPinned'] == true;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        key: const Key('home.milestoneCard'),
        onTap: () => _showMilestonesManagerSheet(context, ref, project),
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Container(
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
                  Icon(
                    isPinned ? Icons.push_pin_rounded : Icons.flag_rounded,
                    size: 16,
                    color: AppTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Milestone',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    milestones.length > 1
                        ? 'View all (${milestones.length})'
                        : 'Manage',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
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
              const SizedBox(height: 6),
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
        ),
      ),
    );
  }

  void _showMilestonesManagerSheet(
    BuildContext context,
    WidgetRef ref,
    Project project,
  ) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => Consumer(
        builder: (_, sheetRef, _) {
          final milestonesAsync = sheetRef.watch(projectMilestonesProvider(project.id));
          final items = milestonesAsync.valueOrNull ?? const [];
          final isLight = Theme.of(sheetCtx).brightness == Brightness.light;
          final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF18181B);
          final cardBg = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF121214);
          final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
          final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
          final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

          return Container(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(sheetCtx).size.height * 0.78),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
              border: Border(top: BorderSide(color: border)),
            ),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Icon(Icons.flag_rounded, color: AppTheme.accent, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Project Milestones (${items.length})',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: textPrimary),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      'Pin your top goal to show it on Home, or delete goals you no longer need.',
                      style: TextStyle(fontSize: 12, color: textSecondary),
                    ),
                    const SizedBox(height: 12),
                    if (items.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          'No active milestones. Ask Trimqa Manager AI to add a goal anytime.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, color: textSecondary),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: items.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final m = items[idx];
                            final id = '${m['id'] ?? ''}';
                            final title = '${m['title'] ?? 'Milestone'}';
                            final current = (m['currentCount'] as num?)?.toInt() ?? 0;
                            final target = ((m['targetCount'] as num?)?.toInt() ?? 1).clamp(1, 999999);
                            final unit = '${m['unit'] ?? 'videos'}';
                            final cadence = m['cadence'] as String?;
                            final pinned = m['isPinned'] == true || (items.every((x) => x['isPinned'] != true) && idx == 0);
                            final pct = (current / target).clamp(0.0, 1.0);

                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: cardBg,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: pinned ? AppTheme.primary.withValues(alpha: 0.5) : border,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, color: textPrimary),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: pinned ? 'Pinned to Home' : 'Pin to Home',
                                        visualDensity: VisualDensity.compact,
                                        onPressed: pinned || id.isEmpty
                                            ? null
                                            : () async {
                                                await sheetRef.read(socialApiProvider).updateMilestone(
                                                      project.id,
                                                      id,
                                                      isPinned: true,
                                                    );
                                                sheetRef.invalidate(projectMilestonesProvider(project.id));
                                              },
                                        icon: Icon(
                                          pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                                          size: 18,
                                          color: pinned ? AppTheme.primary : textSecondary,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Delete milestone',
                                        visualDensity: VisualDensity.compact,
                                        onPressed: id.isEmpty
                                            ? null
                                            : () async {
                                                final ok = await confirm(
                                                  sheetCtx,
                                                  title: 'Delete milestone?',
                                                  message: 'Remove "$title" from this project?',
                                                  action: 'Delete',
                                                  destructive: true,
                                                );
                                                if (!ok) return;
                                                await sheetRef.read(socialApiProvider).deleteMilestone(project.id, id);
                                                sheetRef.invalidate(projectMilestonesProvider(project.id));
                                              },
                                        icon: Icon(Icons.delete_outline_rounded, size: 18, color: AppTheme.error),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          cadence?.isNotEmpty == true ? cadence! : '$target $unit goal',
                                          style: TextStyle(fontSize: 11, color: textSecondary),
                                        ),
                                      ),
                                      Text(
                                        '$current / $target $unit',
                                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.primary),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: LinearProgressIndicator(
                                      value: pct,
                                      minHeight: 5,
                                      backgroundColor: bg,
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
                      ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.of(sheetCtx).pop();
                        show180ManagerCopilot(context, projectId: project.id);
                      },
                      icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                      label: const Text('Ask AI to Set or Delete Milestone'),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  static const _rangeOptions = <(String id, String label)>[
    ('current_month', 'This Month'),
    ('2m', '2 Months'),
    ('3m', '3 Months'),
    ('4m', '4 Months'),
    ('all', 'All Time'),
  ];

  Widget _buildPerformanceHeaderControls(
    BuildContext context,
    WidgetRef ref,
    Project project,
  ) {
    final range = ref.watch(dashboardAnalyticsRangeProvider(project.id));
    final currentLabel = _rangeOptions
        .where((e) => e.$1 == range)
        .map((e) => e.$2)
        .firstOrNull ?? 'This Month';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PopupMenuButton<String>(
          key: const Key('home.analyticsRangeFilter'),
          tooltip: 'Filter performance timeframe',
          initialValue: range,
          onSelected: (next) {
            ref.read(dashboardAnalyticsRangeProvider(project.id).notifier).state = next;
          },
          itemBuilder: (_) => [
            for (final (id, lbl) in _rangeOptions)
              PopupMenuItem<String>(
                value: id,
                child: Row(
                  children: [
                    Expanded(child: Text(lbl)),
                    if (id == range) Icon(Icons.check_rounded, size: 16, color: AppTheme.primary),
                  ],
                ),
              ),
          ],
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.calendar_today_rounded, size: 11.5, color: AppTheme.primary),
                const SizedBox(width: 4),
                Text(
                  currentLabel,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                ),
                const SizedBox(width: 2),
                Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: AppTheme.textSecondary),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _connectPlatformFromHome(
    BuildContext context,
    WidgetRef ref,
    String projectId,
    SocialPlatform platform,
  ) async {
    await ref.read(inFlightActionsProvider.notifier).runExclusive(
      'account:connect:${platform.id}',
      () async {
        final uri = await guarded(
          context,
          () => ref.read(socialApiProvider).startAccountOAuth(platform, projectId: projectId),
        );
        if (uri == null || !context.mounted) return;
        if (uri.scheme == AppConfig.deepLinkScheme) {
          ref.read(deepLinksProvider).routeFor(uri);
          return;
        }
        if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && context.mounted) {
          showError(context, 'Could not open browser for ${platform.label}.');
        }
      },
    );
  }

  Widget _buildCrossPlatformViewsCard(
    BuildContext context,
    WidgetRef ref,
    Project project,
    DateTime now,
  ) {
    final range = ref.watch(dashboardAnalyticsRangeProvider(project.id));
    final summariesAsync = ref.watch(
      projectPlatformSummariesProvider(project.id),
    );
    final metricsAsync = ref.watch(projectLiveMetricsProvider(project.id));
    final accounts = project.socialAccounts;

    final liveByPlat = <String, Map<String, dynamic>>{};
    for (final m
        in metricsAsync.valueOrNull ?? const <Map<String, dynamic>>[]) {
      final p = (m['platform'] as String? ?? '').toLowerCase();
      if (p.isNotEmpty) liveByPlat[p] = m;
    }

    final summaries = summariesAsync.valueOrNull ?? const <Json>[];
    final summaryByPlat = <String, Json>{
      for (final s in summaries) jStrOr(s['platform'], '').toLowerCase(): s,
    };

    const ordered = [
      SocialPlatform.facebook,
      SocialPlatform.instagram,
      SocialPlatform.linkedin,
      SocialPlatform.youtube,
    ];

    final connectedPlatforms = <SocialPlatform>[];
    for (final p in ordered) {
      final isConn = summaryByPlat[p.id] != null
          ? jBool(summaryByPlat[p.id]!['connected']) ||
              accounts.any((a) => a.platform == p && a.isActive)
          : accounts.any((a) => a.platform == p && a.isActive);
      if (isConn) connectedPlatforms.add(p);
    }

    // New user / 0 connected platforms: show clean icon + Connect button tiles without truncated text labels.
    if (connectedPlatforms.isEmpty) {
      return Column(
        key: const Key('home.emptyConnectGrid'),
        children: [
          for (var r = 0; r < 2; r++) ...[
            if (r > 0) const SizedBox(height: 8),
            Row(
              children: [
                for (var c = 0; c < 2; c++) ...[
                  if (c > 0) const SizedBox(width: 8),
                  Expanded(
                    child: () {
                      final plat = ordered[r * 2 + c];
                      return SectionCard(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        borderColor: AppTheme.borderSubtle,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            PlatformBrandIcon(platform: plat, size: 28),
                            const SizedBox(width: 8),
                            FilledButton.tonal(
                              key: Key('home.connect.${plat.id}'),
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                minimumSize: const Size(0, 32),
                              ),
                              onPressed: () => _connectPlatformFromHome(context, ref, project.id, plat),
                              child: const Text('Connect', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),
                      );
                    }(),
                  ),
                ],
              ],
            ),
          ],
        ],
      );
    }

    // Adaptive connected-only row: 1 connected fills 100% width, 2 -> 50% each, 3 -> 33% each, 4 -> 25% each.
    final isWideSingle = connectedPlatforms.length == 1;
    return Row(
      key: const Key('home.connectedPlatformRow'),
      children: [
        for (var i = 0; i < connectedPlatforms.length; i++) ...[
          Expanded(
            child: _CompactPlatformCard(
              platform: connectedPlatforms[i],
              summary: summaryByPlat[connectedPlatforms[i].id],
              fallbackViews: (liveByPlat[connectedPlatforms[i].id]?['views'] as num?) ??
                  (liveByPlat[connectedPlatforms[i].id]?['reach'] as num?) ??
                  0,
              fallbackFollowers: (liveByPlat[connectedPlatforms[i].id]?['followersCount'] as num?) ?? 0,
              connected: true,
              isWideSingle: isWideSingle,
              loading: summariesAsync.isLoading && summaryByPlat.isEmpty,
              onTapCard: () => showChannelAnalyticsSheet(
                context,
                platform: connectedPlatforms[i].id,
                projectId: project.id,
                projectName: project.name,
                initialRange: range,
              ),
            ),
          ),
          if (i < connectedPlatforms.length - 1) const SizedBox(width: 6),
        ],
      ],
    );
  }

  Future<void> _confirmAndDeletePost(BuildContext context, WidgetRef ref, SocialPost post) async {
    final ok = await confirm(
      context,
      title: 'Delete post?',
      message: 'Remove "${post.displayTitle}"${post.status == PostStatus.scheduled ? ' and cancel its scheduled publish' : ''}?',
      action: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    try {
      await ref.read(socialApiProvider).deletePost(post.id);
      if (post.projectId != null) {
        ref.invalidate(projectDashboardProvider(post.projectId!));
        ref.invalidate(projectActivityProvider(post.projectId!));
      }
      ref.invalidate(projectPostsProvider);
      if (context.mounted) showSuccess(context, 'Post deleted');
    } catch (e) {
      if (context.mounted) showError(context, 'Could not delete post: ${errorText(e)}');
    }
  }

  Widget _buildNextDropSpotlightCard(BuildContext context, WidgetRef ref, SocialPost post) {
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
              if (post.status != PostStatus.publishing) ...[
                const SizedBox(width: 2),
                IconButton(
                  tooltip: 'Delete post',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  icon: Icon(Icons.delete_outline_rounded, size: 17, color: AppTheme.textMuted),
                  onPressed: () => _confirmAndDeletePost(context, ref, post),
                ),
              ],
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
    this.fallbackFollowers = 0,
    required this.connected,
    this.isWideSingle = false,
    required this.loading,
    required this.onTapCard,
  });

  final SocialPlatform platform;
  final Json? summary;
  final num fallbackViews;
  final num fallbackFollowers;
  final bool connected;
  final bool isWideSingle;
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
    final followers = jInt(summary?['followersCount']) ?? fallbackFollowers;
    final uploaded = jInt(summary?['totalVideosUploaded']) ?? 0;
    final engRate = (summary?['engagementRate'] as num?)?.toDouble() ?? 0.0;
    final latest = summary?['latestVideo'] is Map
        ? jMap(summary!['latestVideo'])
        : null;
    final latestDate = latest == null ? null : jDate(latest['publishedAt']);

    if (isWideSingle) {
      return SectionCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        borderColor: platform.color.withValues(alpha: 0.45),
        onTap: onTapCard,
        child: Row(
          children: [
            PlatformBrandIcon(platform: platform, size: 26),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _shortName(),
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: AppTheme.textPrimary),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    engRate > 0 ? '${engRate.toStringAsFixed(1)}% ER · $uploaded posts' : '$uploaded ${uploaded == 1 ? 'post' : 'posts'} · ${_lastAge(latestDate)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  loading ? '…' : _formatCompact(followers),
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: AppTheme.textPrimary),
                ),
                Text('followers', style: TextStyle(fontSize: 9.5, color: AppTheme.textMuted, fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(width: 14),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  loading ? '…' : _formatCompact(views),
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: AppTheme.primary),
                ),
                Text('views', style: TextStyle(fontSize: 9.5, color: AppTheme.textMuted, fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.textMuted),
          ],
        ),
      );
    }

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
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              loading ? '…' : _formatCompact(views),
              maxLines: 1,
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 13.5,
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
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '${loading ? '…' : _formatCompact(followers)} followers',
              maxLines: 1,
              style: TextStyle(
                fontSize: 9.5,
                color: AppTheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '$uploaded ${uploaded == 1 ? 'post' : 'posts'}',
              style: TextStyle(
                fontSize: 9,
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
                fontSize: 8.5,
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

/// Compact post row used across the app. Supports optional multi-select mode and delete actions.
class PostTile extends StatelessWidget {
  const PostTile({
    super.key,
    required this.post,
    this.trailing,
    this.onTapOverride,
    this.onLongPress,
    this.selectable = false,
    this.selected = false,
    this.onSelectedChanged,
    this.onDelete,
  });

  final SocialPost post;
  final Widget? trailing;
  final VoidCallback? onTapOverride;
  final VoidCallback? onLongPress;
  final bool selectable;
  final bool selected;
  final ValueChanged<bool>? onSelectedChanged;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: 8),
    child: SectionCard(
      padding: EdgeInsets.all(12),
      borderColor: selected ? AppTheme.primary : null,
      onTap: selectable
          ? () => onSelectedChanged?.call(!selected)
          : (onTapOverride ?? () => context.push('/posts/${post.id}')),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPress: onLongPress,
        child: Row(
        children: [
          if (selectable) ...[
            Checkbox(
              value: selected,
              onChanged: (v) => onSelectedChanged?.call(v == true),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            const SizedBox(width: 4),
          ],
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
        if (!selectable && onDelete != null && post.status != PostStatus.publishing)
          IconButton(
            tooltip: 'Delete post',
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.delete_outline_rounded, size: 18, color: AppTheme.textMuted),
            onPressed: onDelete,
          ),
        ?trailing,
      ],
      ),
      ),
    ),
  );
}

/// Icon-only expandable floating radial menu ("pizza arc") anchored at bottom-right of Home.
/// Reveals Content, Trend Lab, and Shared Content icon buttons cleanly without text labels.
class _HomeRadialFabMenu extends StatefulWidget {
  const _HomeRadialFabMenu({
    required this.projectId,
    required this.sharedBadgeCount,
    required this.onOpenContent,
    required this.onOpenTrendLab,
    required this.onOpenSharedContent,
  });

  final String projectId;
  final int sharedBadgeCount;
  final VoidCallback onOpenContent;
  final VoidCallback onOpenTrendLab;
  final VoidCallback onOpenSharedContent;

  @override
  State<_HomeRadialFabMenu> createState() => _HomeRadialFabMenuState();
}

class _HomeRadialFabMenuState extends State<_HomeRadialFabMenu>
    with SingleTickerProviderStateMixin {
  bool _open = false;
  late final AnimationController _ctl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _ctl,
    curve: Curves.easeOutBack,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _toggle() {
    setState(() {
      _open = !_open;
      if (_open) {
        _ctl.forward();
      } else {
        _ctl.reverse();
      }
    });
  }

  void _runAndClose(VoidCallback fn) {
    if (_open) _toggle();
    fn();
  }

  Widget _radialButton({
    required Key key,
    required IconData icon,
    required Color color,
    required String tooltip,
    required Offset targetOffset,
    required VoidCallback onTap,
    int badgeCount = 0,
  }) {
    return AnimatedBuilder(
      animation: _curve,
      builder: (_, child) {
        final t = _curve.value.clamp(0.0, 1.15);
        return Positioned(
          right: 4 + (-targetOffset.dx) * t,
          bottom: 4 + (-targetOffset.dy) * t,
          child: IgnorePointer(
            ignoring: !_open,
            child: Opacity(
              opacity: _curve.value.clamp(0.0, 1.0),
              child: Transform.scale(
                scale: 0.4 + 0.6 * _curve.value.clamp(0.0, 1.0),
                child: child,
              ),
            ),
          ),
        );
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Tooltip(
            message: tooltip,
            child: Material(
              color: color,
              elevation: 5,
              shape: const CircleBorder(),
              child: InkWell(
                key: key,
                customBorder: const CircleBorder(),
                onTap: () => _runAndClose(onTap),
                child: SizedBox(
                  width: 46,
                  height: 46,
                  child: Icon(icon, color: Colors.white, size: 22),
                ),
              ),
            ),
          ),
          if (badgeCount > 0)
            Positioned(
              right: -2,
              top: -2,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: AppTheme.error,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  badgeCount > 99 ? '99+' : '$badgeCount',
                  style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w800),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = _open ? 160.0 : 56.0;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.bottomRight,
        children: [
          _radialButton(
            key: const Key('home.fab.content'),
            icon: Icons.view_list_rounded,
            color: AppTheme.primary,
            tooltip: 'Content & Publishing',
            targetOffset: const Offset(0, -86),
            onTap: widget.onOpenContent,
          ),
          _radialButton(
            key: const Key('home.fab.trendLab'),
            icon: Icons.local_fire_department_rounded,
            color: AppTheme.accent,
            tooltip: 'Trend Lab',
            targetOffset: const Offset(-61, -61),
            onTap: widget.onOpenTrendLab,
          ),
          _radialButton(
            key: const Key('home.fab.sharedContent'),
            icon: Icons.share_rounded,
            color: AppTheme.success,
            tooltip: 'Shared Content',
            targetOffset: const Offset(-86, 0),
            badgeCount: widget.sharedBadgeCount,
            onTap: widget.onOpenSharedContent,
          ),
          Stack(
            clipBehavior: Clip.none,
            children: [
              FloatingActionButton(
                key: const Key('home.radialFab'),
                heroTag: 'home.radial.main',
                tooltip: _open ? 'Close shortcuts' : 'Content, Trend Lab & Shared Content',
                onPressed: _toggle,
                child: Icon(_open ? Icons.close_rounded : Icons.grid_view_rounded),
              ),
              if (!_open && widget.sharedBadgeCount > 0)
                Positioned(
                  right: 0,
                  top: 0,
                  child: Container(
                    width: 11,
                    height: 11,
                    decoration: BoxDecoration(
                      color: AppTheme.success,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class RecentActivityFeed extends StatefulWidget {
  const RecentActivityFeed({super.key, required this.items});
  final List<ActivityItem> items;

  @override
  State<RecentActivityFeed> createState() => _RecentActivityFeedState();
}

class _RecentActivityFeedState extends State<RecentActivityFeed> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String _filter = 'all';

  static const _filters = [
    ('all', 'All'),
    ('published', 'Published'),
    ('scheduled', 'Scheduled'),
    ('updated', 'Updated'),
    ('media', 'Media'),
  ];

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _normalizedStatus(ActivityItem a) {
    final s = (a.status ?? '').toLowerCase();
    final desc = (a.description ?? '').toLowerCase();
    final act = (a.action ?? '').toLowerCase();
    if (s.contains('partially') || desc.contains('partially published')) return 'partially_published';
    if (s == 'published' || act == 'published') return 'published';
    if (s == 'scheduled' || act == 'scheduled' || desc.contains('scheduled')) return 'scheduled';
    if (s == 'failed' || act == 'failed' || desc.contains('failed')) return 'failed';
    return 'updated';
  }

  bool _matchesFilter(ActivityItem a) {
    if (_filter == 'all') return true;
    final norm = _normalizedStatus(a);
    return switch (_filter) {
      'published' => norm == 'published' || norm == 'partially_published',
      'scheduled' => norm == 'scheduled',
      'updated' => norm == 'updated' || norm == 'failed',
      'media' => a.type == 'video' || a.type == 'calendar' || a.type == 'shared',
      _ => true,
    };
  }

  bool _matchesQuery(ActivityItem a) {
    if (_query.isEmpty) return true;
    final q = _query.toLowerCase();
    return a.title.toLowerCase().contains(q) ||
        (a.description?.toLowerCase().contains(q) ?? false) ||
        (a.action?.toLowerCase().contains(q) ?? false);
  }

  String _summaryText(ActivityItem a) {
    final raw = (a.description ?? '').trim();
    if (raw.isEmpty) {
      final act = (a.action ?? a.type).replaceAll('_', ' ').trim();
      return act.isEmpty ? 'Updated' : act[0].toUpperCase() + act.substring(1);
    }
    var clean = raw.replaceFirst(RegExp(r'^Post is now in\s+', caseSensitive: false), '').trim();
    clean = clean.replaceAllMapped(RegExp(r'\s*\((v\d+)\)$'), (m) => ' · ${m.group(1)}');
    if (clean.isEmpty) return 'Updated';
    return clean[0].toUpperCase() + clean.substring(1);
  }

  (IconData, Color) _iconFor(ActivityItem a) {
    final norm = _normalizedStatus(a);
    if (a.type == 'video') {
      return norm == 'failed'
          ? (Icons.error_outline_rounded, AppTheme.error)
          : (Icons.movie_creation_outlined, AppTheme.primary);
    }
    if (a.type == 'calendar') return (Icons.calendar_month_outlined, AppTheme.accent);
    if (a.type == 'shared') return (Icons.share_outlined, AppTheme.primary);
    if (a.type == 'approval') return (Icons.verified_outlined, AppTheme.success);
    if (a.type == 'task') return (Icons.task_alt_rounded, AppTheme.accent);

    return switch (norm) {
      'published' => (Icons.check_circle_outline_rounded, AppTheme.success),
      'partially_published' => (Icons.published_with_changes_rounded, AppTheme.warning),
      'scheduled' => (Icons.schedule_rounded, AppTheme.accent),
      'failed' => (Icons.error_outline_rounded, AppTheme.error),
      _ => (Icons.edit_note_rounded, AppTheme.textSecondary),
    };
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) {
      return const SectionCard(child: Text('No activity yet.'));
    }

    final isLight = Theme.of(context).brightness == Brightness.light;
    final activeBlue = isLight ? AppTheme.primary : const Color(0xFF60A5FA);
    final filtered = widget.items.where((a) => _matchesFilter(a) && _matchesQuery(a)).toList();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: AppDecorations.card(radius: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('activity.searchInput'),
            controller: _searchController,
            onChanged: (v) => setState(() => _query = v.trim()),
            style: TextStyle(fontSize: 13, color: AppTheme.textPrimary),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search activity...',
              hintStyle: TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
              prefixIcon: Icon(Icons.search_rounded, size: 17, color: AppTheme.textMuted),
              prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              suffixIcon: _query.isNotEmpty
                  ? IconButton(
                      icon: Icon(Icons.close_rounded, size: 16, color: AppTheme.textMuted),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                    )
                  : null,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              filled: true,
              fillColor: AppTheme.surfaceElevated,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: AppTheme.borderSubtle),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: AppTheme.borderSubtle),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: AppTheme.primary),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (id, label) in _filters)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InkWell(
                      key: Key('activity.filter.$id'),
                      onTap: () => setState(() => _filter = id),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        height: 28,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _filter == id ? AppTheme.primary.withValues(alpha: 0.14) : AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _filter == id ? AppTheme.primary.withValues(alpha: 0.45) : AppTheme.borderSubtle,
                          ),
                        ),
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: _filter == id ? FontWeight.w600 : FontWeight.w500,
                            color: _filter == id ? activeBlue : AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Divider(color: AppTheme.borderSubtle, height: 1),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: Text(
                  'No matching activity.',
                  style: TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
                ),
              ),
            )
          else
            for (var i = 0; i < filtered.length; i++) ...[
              _ActivityRowTile(
                item: filtered[i],
                summary: _summaryText(filtered[i]),
                iconData: _iconFor(filtered[i]),
                onTap: filtered[i].resolvedRoute == null
                    ? null
                    : () => context.push(filtered[i].resolvedRoute!),
              ),
              if (i < filtered.length - 1)
                Divider(color: AppTheme.borderSubtle, height: 1, indent: 46),
            ],
        ],
      ),
    );
  }
}

class _ActivityRowTile extends StatelessWidget {
  const _ActivityRowTile({
    required this.item,
    required this.summary,
    required this.iconData,
    this.onTap,
  });

  final ActivityItem item;
  final String summary;
  final (IconData, Color) iconData;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = iconData;
    final exactDate = item.timestamp != null
        ? DateFormat('MMM d, HH:mm').format(item.timestamp!.toLocal())
        : '';

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: AppDecorations.iconBadge(color, radius: 9),
              child: Icon(icon, size: 17, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    summary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
            if (exactDate.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(
                exactDate,
                style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
              ),
            ],
            if (onTap != null) ...[
              const SizedBox(width: 2),
              Icon(Icons.chevron_right_rounded, size: 16, color: AppTheme.textMuted),
            ],
          ],
        ),
      ),
    );
  }
}

