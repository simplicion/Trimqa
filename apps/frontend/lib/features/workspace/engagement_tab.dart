import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/providers.dart';
import '../../core/state/optimistic_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../inbox/ai_inbox_settings_sheet.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../core/widgets/universal_skeleton.dart';
import '../../data/models/engagement_rule.dart';
import '../../data/models/inbox.dart';
import '../../data/models/platform.dart';
import '../../data/models/project.dart';
import '../../data/models/social_account.dart';
import 'account_media_picker.dart';
import 'accounts_tab.dart';

final engagementRulesProvider = FutureProvider.autoDispose.family<List<EngagementRule>, String>((ref, projectId) {
  return ref.watch(socialApiProvider).listEngagementRules(projectId: projectId);
});

final optimisticEngagementRulesOverlayProvider = StateNotifierProvider.family<
    OptimisticOverlayNotifier<EngagementRule>,
    OptimisticOverlayState<EngagementRule>,
    String>(
  (ref, projectId) => OptimisticOverlayNotifier<EngagementRule>(idOf: (r) => r.id),
);

final optimisticEngagementRulesProvider = Provider.autoDispose
    .family<AsyncValue<List<EngagementRule>>, String>((ref, projectId) {
  final base = ref.watch(engagementRulesProvider(projectId));
  final overlay = ref.watch(optimisticEngagementRulesOverlayProvider(projectId));
  final notifier = ref.read(optimisticEngagementRulesOverlayProvider(projectId).notifier);
  overlay;
  return base.whenData((list) => notifier.merge(list));
});

final engagementRuleDetailProvider = FutureProvider.autoDispose.family<EngagementRule, String>((ref, ruleId) {
  return ref.watch(socialApiProvider).getEngagementRule(ruleId);
});

final engagementStatsProvider = FutureProvider.autoDispose.family<EngagementStats, String>((ref, projectId) {
  return ref.watch(socialApiProvider).getEngagementStats(projectId: projectId);
});

Future<void> _openExternalUrl(BuildContext context, String? rawUrl) async {
  if (rawUrl == null || rawUrl.trim().isEmpty) return;
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null) return;
  if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    if (context.mounted) showError(context, 'Could not open link.');
  }
}

/// 180 Engagement Automation Tab for Projects
class EngagementTab extends ConsumerStatefulWidget {
  const EngagementTab({super.key, required this.project});
  final Project project;

  @override
  ConsumerState<EngagementTab> createState() => _EngagementTabState();
}

class _EngagementTabState extends ConsumerState<EngagementTab> {
  final TextEditingController _searchCtl = TextEditingController();
  String _searchQuery = '';

  Project get project => widget.project;

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _toggleAutoDmQuick(BuildContext context, List<AiInboxAccount> accounts, bool turnOn) async {
    final dmEligible = accounts.where((a) => a.dmSupported).toList();
    if (dmEligible.isEmpty) {
      await showAiInboxSettings(context, projectId: project.id);
      return;
    }
    final boolKey = 'auto_dm:${project.id}';
    await ref.read(inFlightActionsProvider.notifier).runExclusive('engagement:auto_dm:${project.id}', () async {
      final epoch = ref.read(optimisticBoolMapProvider.notifier).setOptimistic(boolKey, turnOn);
      try {
        await ref.read(socialApiProvider).setAiInboxModeBulk(
          turnOn ? 'qualify' : 'off',
          projectId: project.id,
        );
        ref.invalidate(aiInboxSettingsProvider(project.id));
        try {
          await ref.read(aiInboxSettingsProvider(project.id).future);
        } catch (_) {}
        ref.read(optimisticBoolMapProvider.notifier).clearIfCurrent(boolKey, epoch);
      } catch (e) {
        ref.read(optimisticBoolMapProvider.notifier).setOptimistic(boolKey, !turnOn);
        ref.read(optimisticBoolMapProvider.notifier).clearIfCurrent(boolKey, epoch + 1);
        showGlobalError('Could not update Auto-DM: ${errorText(e)}');
      }
    });
  }

  void _openRuleFormSheet(BuildContext context, {EngagementRule? editing}) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _EngagementRuleFormSheet(projectId: project.id, editing: editing),
    );
  }

  void _openRuleDetailSheet(BuildContext context, EngagementRule rule) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _RuleDetailSheet(
        ruleId: rule.id,
        initialRule: rule,
        projectId: project.id,
        onEdit: (latest) => _openRuleFormSheet(context, editing: latest),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rulesAsync = ref.watch(optimisticEngagementRulesProvider(project.id));
    final statsAsync = ref.watch(engagementStatsProvider(project.id));
    final aiDmAsync = ref.watch(aiInboxSettingsProvider(project.id));
    final accounts = ref.watch(projectAccountsProvider(project.id)).valueOrNull ?? const <SocialAccount>[];
    final accountById = {for (final a in accounts) a.id: a};

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openRuleFormSheet(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New Automation'),
        backgroundColor: AppTheme.primary,
        foregroundColor: Colors.white,
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          try {
            await ref.read(socialApiProvider).syncEngagement(projectId: project.id);
          } catch (_) {}
          ref.invalidate(engagementRulesProvider(project.id));
          ref.invalidate(engagementStatsProvider(project.id));
          ref.invalidate(aiInboxSettingsProvider(project.id));
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 100),
          children: [
            _buildTopActionStrip(
              context,
              automationCount: rulesAsync.valueOrNull?.length ?? statsAsync.valueOrNull?.totalAutomations ?? 0,
              aiDmAsync: aiDmAsync,
            ),
            const SizedBox(height: 16),
            const SectionHeader('Automations'),
            const SizedBox(height: 6),
            TextField(
              key: const Key('engagement.searchInput'),
              controller: _searchCtl,
              onChanged: (v) => setState(() => _searchQuery = v.trim().toLowerCase()),
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Search automations, handles, or keywords...',
                hintStyle: TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
                prefixIcon: Icon(Icons.search_rounded, size: 18, color: AppTheme.textMuted),
                prefixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 36),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: Icon(Icons.close_rounded, size: 16, color: AppTheme.textMuted),
                        onPressed: () {
                          _searchCtl.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                filled: true,
                fillColor: AppTheme.surface,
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
            const SizedBox(height: 10),
            rulesAsync.when(
              data: (rules) {
                if (rules.isEmpty) {
                  return EmptyView(
                    icon: Icons.auto_fix_high_rounded,
                    title: 'No Automations Yet',
                    message: 'Create a comment or DM automation rule to reply and capture leads automatically.',
                    actionLabel: 'Create Automation',
                    onAction: () => _openRuleFormSheet(context),
                  );
                }
                final filtered = _searchQuery.isEmpty
                    ? rules
                    : rules.where((r) {
                        final acc = r.socialAccountId == null ? null : accountById[r.socialAccountId];
                        final haystack = [
                          r.name,
                          r.triggerType,
                          r.targetPostTitle ?? '',
                          r.triggerKeywords.join(' '),
                          acc?.username ?? '',
                          acc?.accountName ?? '',
                          acc?.platform.label ?? '',
                        ].join(' ').toLowerCase();
                        return haystack.contains(_searchQuery);
                      }).toList();
                if (filtered.isEmpty) {
                  return EmptyView(
                    icon: Icons.search_off_rounded,
                    title: 'No Matching Automations',
                    message: 'No rules match "$_searchQuery".',
                  );
                }
                return ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) => _RuleCard(
                    rule: filtered[i],
                    projectId: project.id,
                    onTap: () => _openRuleDetailSheet(context, filtered[i]),
                  ),
                );
              },
              loading: () => const UniversalSkeleton(type: SkeletonType.table),
              error: (err, _) => ErrorView(
                error: err,
                compact: true,
                onRetry: () => ref.invalidate(engagementRulesProvider(project.id)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopActionStrip(
    BuildContext context, {
    required int automationCount,
    required AsyncValue<List<AiInboxAccount>> aiDmAsync,
  }) {
    final accounts = aiDmAsync.valueOrNull ?? const [];
    final activePlatforms = accounts
        .where((a) => a.mode != 'off' && a.dmSupported)
        .map((a) => a.platform.label)
        .toSet()
        .toList();
    final optimisticAutoDm = ref.watch(optimisticBoolMapProvider)['auto_dm:${project.id}'];
    final isOn = optimisticAutoDm ?? activePlatforms.isNotEmpty;

    return SizedBox(
      height: 64,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 68, maxWidth: 88),
            child: Container(
              key: const Key('engagement.automationCount'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      '$automationCount',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      automationCount == 1 ? 'Automation' : 'Automations',
                      maxLines: 1,
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Material(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                key: const Key('engagement.autoDmCard'),
                borderRadius: BorderRadius.circular(14),
                onTap: () => showAiInboxSettings(context, projectId: project.id),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isOn ? AppTheme.primary.withValues(alpha: 0.45) : AppTheme.borderSubtle,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: isOn ? AppTheme.success : AppTheme.textMuted,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const Flexible(
                                  child: Text(
                                    'Auto-DM',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              isOn ? '${activePlatforms.join(', ')} · Tap to edit' : 'Tap to configure',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      SizedBox(
                        width: 38,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Switch.adaptive(
                            key: const Key('engagement.autoDmSwitch'),
                            value: isOn,
                            activeTrackColor: AppTheme.primary,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            onChanged: (v) => _toggleAutoDmQuick(context, accounts, v),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Material(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              key: const Key('engagement.viewLeads'),
              borderRadius: BorderRadius.circular(14),
              onTap: () => context.push('/projects/${project.id}/leads'),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.person_pin_rounded, size: 18, color: AppTheme.success),
                    const SizedBox(height: 2),
                    const Text('Leads', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RuleCard extends ConsumerWidget {
  const _RuleCard({
    required this.rule,
    required this.projectId,
    required this.onTap,
  });

  final EngagementRule rule;
  final String projectId;
  final VoidCallback onTap;

  String _formatTriggerLabel() {
    if (rule.triggerType == 'comment_any') return 'Any Comment';
    if (rule.triggerType == 'dm_inbound') return 'Inbound DM';
    return 'Keyword Match';
  }

  String _targetTitle() {
    if (rule.targetPostTitle != null && rule.targetPostTitle!.trim().isNotEmpty) {
      return rule.targetPostTitle!.trim();
    }
    if (rule.platformMediaId != null && rule.platformMediaId!.isNotEmpty) {
      return 'Post ${rule.platformMediaId!.length > 10 ? rule.platformMediaId!.substring(rule.platformMediaId!.length - 8) : rule.platformMediaId}';
    }
    return 'Specific Post';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(projectAccountsProvider(projectId)).valueOrNull ?? const <SocialAccount>[];
    final linkedAccount = rule.socialAccountId == null
        ? null
        : accounts.where((a) => a.id == rule.socialAccountId).firstOrNull;
    final isSpecificPost = rule.postId != null || rule.platformMediaId != null;

    return Material(
      color: AppTheme.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: rule.isActive ? AppTheme.primary.withValues(alpha: 0.35) : AppTheme.borderSubtle,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (linkedAccount != null)
                    PlatformBrandIcon(platform: linkedAccount.platform, size: 17)
                  else
                    Icon(
                      Icons.auto_fix_high_rounded,
                      color: rule.isActive ? AppTheme.primary : AppTheme.textSecondary,
                      size: 17,
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rule.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          [
                            if (linkedAccount != null)
                              '@${linkedAccount.username?.isNotEmpty == true ? linkedAccount.username! : linkedAccount.accountName}',
                            _formatTriggerLabel(),
                            if (rule.requireFollow) 'Follow',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    height: 28,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Switch.adaptive(
                        value: rule.isActive,
                        activeTrackColor: AppTheme.primary,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onChanged: (nextVal) async {
                          await ref.read(inFlightActionsProvider.notifier).runExclusive(
                            'engagement:toggle:${rule.id}',
                            () async {
                              final overlay = ref.read(optimisticEngagementRulesOverlayProvider(projectId).notifier);
                              final epoch = overlay.applyPatch(
                                rule.id,
                                rule.copyWith(status: nextVal ? 'active' : 'paused'),
                              );
                              try {
                                await ref.read(socialApiProvider).toggleEngagementRule(rule.id);
                                overlay.commitSuccess(rule.id, epoch);
                                ref.invalidate(engagementRulesProvider(projectId));
                                ref.invalidate(engagementStatsProvider(projectId));
                              } catch (e) {
                                overlay.rollback(rule.id, epoch);
                                showGlobalError('Could not update automation: ${errorText(e)}');
                              }
                            },
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
              if (isSpecificPost || (rule.triggerType == 'comment_keyword' && rule.triggerKeywords.isNotEmpty)) ...[
                const SizedBox(height: 5),
                Row(
                  children: [
                    if (isSpecificPost)
                      Flexible(
                        child: InkWell(
                          onTap: rule.platformMediaPermalink != null && rule.platformMediaPermalink!.isNotEmpty
                              ? () => _openExternalUrl(context, rule.platformMediaPermalink)
                              : onTap,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.play_circle_outline_rounded, size: 13, color: AppTheme.accent),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  _targetTitle(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: rule.platformMediaPermalink != null
                                        ? AppTheme.primary
                                        : AppTheme.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (isSpecificPost && rule.triggerType == 'comment_keyword' && rule.triggerKeywords.isNotEmpty)
                      Text(' · ', style: TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                    if (rule.triggerType == 'comment_keyword' && rule.triggerKeywords.isNotEmpty)
                      Flexible(
                        child: Text(
                          rule.triggerKeywords.take(3).map((k) => '#$k').join(' '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.primary),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _inlineStat(Icons.send_rounded, '${rule.totalDmsSent} DMs', AppTheme.primary),
                          const SizedBox(width: 10),
                          _inlineStat(
                            Icons.chat_bubble_outline_rounded,
                            '${rule.totalCommentReplies} replies',
                            AppTheme.accentBlue,
                          ),
                          const SizedBox(width: 10),
                          _inlineStat(Icons.favorite_rounded, '${rule.totalLiked} likes', AppTheme.accent),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              if (rule.createdAt != null || rule.updatedAt != null) ...[
                const SizedBox(height: 3),
                Text(
                  [
                    if (rule.createdAt != null)
                      'Created ${DateFormat('MMM d, h:mm a').format(rule.createdAt!.toLocal())}',
                    if (rule.updatedAt != null)
                      'Updated ${DateFormat('MMM d, h:mm a').format(rule.updatedAt!.toLocal())}',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10, color: AppTheme.textMuted),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _inlineStat(IconData icon, String label, Color color) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
          ),
        ],
      );
}

/// Detailed Automation Activity & Real Platform Telemetry Sheet.
class _RuleDetailSheet extends ConsumerWidget {
  const _RuleDetailSheet({
    required this.ruleId,
    required this.initialRule,
    required this.projectId,
    required this.onEdit,
  });

  final String ruleId;
  final EngagementRule initialRule;
  final String projectId;
  final void Function(EngagementRule latest) onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(engagementRuleDetailProvider(ruleId));
    final accounts = ref.watch(projectAccountsProvider(projectId)).valueOrNull ?? const <SocialAccount>[];
    final rule = detailAsync.valueOrNull ?? initialRule;
    final linkedAccount = rule.socialAccountId == null
        ? null
        : accounts.where((a) => a.id == rule.socialAccountId).firstOrNull;
    final hasPost = rule.postId != null || rule.platformMediaId != null;
    final postTitle = (rule.targetPostTitle != null && rule.targetPostTitle!.trim().isNotEmpty)
        ? rule.targetPostTitle!.trim()
        : (hasPost ? 'Open target post' : 'All Videos & Posts');

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.96,
      expand: false,
      builder: (ctx, scrollCtl) => Container(
        decoration: AppDecorations.sheet(),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 10, 8),
              child: Column(
                children: [
                  const AppSheetGrabHandle(),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      if (linkedAccount != null) ...[
                        PlatformBrandIcon(platform: linkedAccount.platform, size: 22),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              rule.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.sheetTitle(AppTheme.textPrimary),
                            ),
                            if (linkedAccount != null)
                              Text(
                                '@${linkedAccount.username?.isNotEmpty == true ? linkedAccount.username! : linkedAccount.accountName}',
                                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Edit automation',
                        icon: const Icon(Icons.edit_outlined, size: 20),
                        onPressed: () {
                          Navigator.of(context).pop();
                          onEdit(rule);
                        },
                      ),
                      IconButton(
                        tooltip: 'Delete automation',
                        icon: Icon(Icons.delete_outline_rounded, size: 20, color: AppTheme.error),
                        onPressed: () async {
                          final ok = await confirm(
                            context,
                            title: 'Delete automation?',
                            message: 'This automation rule will be permanently deleted.',
                            action: 'Delete',
                          );
                          if (!ok) return;
                          if (context.mounted) Navigator.of(context).pop();
                          await ref.read(inFlightActionsProvider.notifier).runExclusive(
                            'engagement:delete:${rule.id}',
                            () async {
                              final overlay = ref.read(
                                optimisticEngagementRulesOverlayProvider(projectId).notifier,
                              );
                              final epoch = overlay.markDeleted(rule.id);
                              try {
                                await ref.read(socialApiProvider).deleteEngagementRule(rule.id);
                                overlay.commitSuccess(rule.id, epoch);
                                ref.invalidate(engagementRulesProvider(projectId));
                                ref.invalidate(engagementStatsProvider(projectId));
                              } catch (e) {
                                overlay.rollback(rule.id, epoch);
                                showGlobalError('Could not delete automation: ${errorText(e)}');
                              }
                            },
                          );
                        },
                      ),
                      IconButton(
                        icon: Icon(Icons.close_rounded, color: AppTheme.textMuted),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: AppTheme.border),
            Expanded(
              child: ListView(
                controller: scrollCtl,
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
                children: [
                  // Clickable specific target post
                  if (hasPost)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: SectionCard(
                        padding: const EdgeInsets.all(12),
                        onTap: rule.platformMediaPermalink != null && rule.platformMediaPermalink!.isNotEmpty
                            ? () => _openExternalUrl(context, rule.platformMediaPermalink)
                            : null,
                        child: Row(
                          children: [
                            MediaThumb(url: rule.platformMediaThumbnail, size: 48),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Target Video / Post',
                                    style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted, fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    postTitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: rule.platformMediaPermalink != null
                                          ? AppTheme.primary
                                          : AppTheme.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (rule.platformMediaPermalink != null && rule.platformMediaPermalink!.isNotEmpty)
                              Icon(Icons.open_in_new_rounded, size: 18, color: AppTheme.primary),
                          ],
                        ),
                      ),
                    ),

                  // 4 Real Telemetry Counters (2x2 grid so multi-word labels stay on one line)
                  Row(
                    children: [
                      Expanded(child: _detailStat('Replies', '${rule.totalCommentReplies}', AppTheme.accentBlue)),
                      const SizedBox(width: 10),
                      Expanded(child: _detailStat('Likes', '${rule.totalLiked}', AppTheme.accent)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: _detailStat('DMs Sent', '${rule.totalDmsSent}', AppTheme.primary)),
                      const SizedBox(width: 10),
                      Expanded(child: _detailStat('Follows', '${rule.totalFollowVerified}', AppTheme.success)),
                    ],
                  ),
                  const SizedBox(height: 16),

                  const SectionHeader('Activity Log'),
                  detailAsync.when(
                    loading: () => const UniversalSkeleton(type: SkeletonType.activity, itemCount: 3),
                    error: (e, _) => ErrorView(
                      error: e,
                      compact: true,
                      onRetry: () => ref.invalidate(engagementRuleDetailProvider(ruleId)),
                    ),
                    data: (loaded) {
                      if (loaded.logs.isEmpty) {
                        return SectionCard(
                          child: Text(
                            'No comments or DMs handled by this automation yet.',
                            style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                          ),
                        );
                      }
                      return Column(
                        children: [
                          for (final log in loaded.logs)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: SectionCard(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text(
                                          '@${log.recipientHandle}',
                                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                        ),
                                        const SizedBox(width: 8),
                                        StatusChip(
                                          label: log.status,
                                          color: log.status == 'success'
                                              ? AppTheme.success
                                              : (log.status == 'failed' ? AppTheme.error : AppTheme.warning),
                                        ),
                                        const Spacer(),
                                        if (log.createdAt != null)
                                          Text(timeAgo(log.createdAt!), style: TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      children: [
                                        if (log.commentLiked)
                                          Text('Liked comment', style: TextStyle(fontSize: 11.5, color: AppTheme.accent, fontWeight: FontWeight.w600)),
                                        if (log.followStatus == 'verified')
                                          Text('Follow verified', style: TextStyle(fontSize: 11.5, color: AppTheme.success, fontWeight: FontWeight.w600)),
                                      ],
                                    ),
                                    if (log.publicReplySent != null && log.publicReplySent!.isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      Text(
                                        'Reply: "${log.publicReplySent}"',
                                        style: TextStyle(fontSize: 12.5, color: AppTheme.textPrimary),
                                      ),
                                    ],
                                    if (log.dmSent != null && log.dmSent!.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        'DM: "${log.dmSent}"',
                                        style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                                      ),
                                    ],
                                    if (log.status != 'success' &&
                                        log.status != 'skipped' &&
                                        log.errorMessage != null &&
                                        log.errorMessage!.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        errorText(log.errorMessage!),
                                        style: TextStyle(fontSize: 11.5, color: AppTheme.error),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _detailStat(String label, String value, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        decoration: AppDecorations.card(
          color: AppTheme.surfaceElevated,
          borderColor: AppTheme.borderSubtle,
          radius: 10,
        ),
        child: Column(
          children: [
            Text(value, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: color)),
            const SizedBox(height: 2),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted)),
          ],
        ),
      );
}

class _EngagementRuleFormSheet extends ConsumerStatefulWidget {
  const _EngagementRuleFormSheet({required this.projectId, this.editing});
  final String projectId;
  final EngagementRule? editing;

  @override
  ConsumerState<_EngagementRuleFormSheet> createState() => _EngagementRuleFormSheetState();
}

class _EngagementRuleFormSheetState extends ConsumerState<_EngagementRuleFormSheet> {
  late final _nameCtl = TextEditingController(text: widget.editing?.name ?? '');
  late final _keywordsCtl = TextEditingController(text: widget.editing?.triggerKeywords.join(', ') ?? '');
  late final _dmTemplateCtl = TextEditingController(text: widget.editing?.actionDmTemplate ?? '');
  late final _deliverableUrlCtl = TextEditingController(text: widget.editing?.actionDmDeliverableUrl ?? '');
  late final _publicReplyCtl = TextEditingController(
    text: (widget.editing?.actionPublicReplies.isNotEmpty ?? false)
        ? widget.editing!.actionPublicReplies.first
        : '',
  );
  late final _beforeFollowCtl = TextEditingController(text: widget.editing?.actionDmBeforeFollowTemplate ?? '');

  late bool _inboundDmMode = widget.editing?.triggerType == 'dm_inbound';
  late bool _requireFollow = widget.editing?.requireFollow ?? false;
  late String? _selectedAccountId = widget.editing?.socialAccountId;
  late String? _selectedPostId = widget.editing?.postId;
  late AccountMediaItem? _selectedMedia = (widget.editing?.platformMediaId != null &&
          widget.editing!.platformMediaId!.isNotEmpty)
      ? AccountMediaItem(
          id: widget.editing!.platformMediaId!,
          platform: '',
          caption: widget.editing!.targetPostTitle,
          permalink: widget.editing!.platformMediaPermalink,
          thumbnailUrl: widget.editing!.platformMediaThumbnail,
        )
      : null;
  late bool _autoLike = widget.editing?.actionAutoLike ?? true;
  late bool _sendDm = widget.editing?.actionSendDm ?? true;
  bool _saving = false;

  bool get _isEditing => widget.editing != null;

  @override
  void dispose() {
    _nameCtl.dispose();
    _keywordsCtl.dispose();
    _dmTemplateCtl.dispose();
    _deliverableUrlCtl.dispose();
    _publicReplyCtl.dispose();
    _beforeFollowCtl.dispose();
    super.dispose();
  }

  void _insertToken(String token, TextEditingController ctl) {
    final text = ctl.text;
    final selection = ctl.selection;
    if (selection.isValid && selection.start >= 0 && selection.end >= 0) {
      final newText = text.replaceRange(selection.start, selection.end, token);
      ctl.text = newText;
      ctl.selection = TextSelection.collapsed(offset: selection.start + token.length);
    } else {
      ctl.text = '$text $token'.trim();
      ctl.selection = TextSelection.collapsed(offset: ctl.text.length);
    }
    setState(() {});
  }

  Future<void> _pickExistingPost(SocialAccount? selectedAccount) async {
    if (selectedAccount == null) {
      showError(context, 'Select a connected account first.');
      return;
    }
    if (selectedAccount.platform != SocialPlatform.instagram && selectedAccount.platform != SocialPlatform.facebook) {
      showError(context, 'Picking an existing platform post is supported for Instagram and Facebook accounts.');
      return;
    }
    final picked = await showModalBottomSheet<AccountMediaItem>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surface,
      builder: (_) => AccountMediaPickerSheet(account: selectedAccount),
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedMedia = picked;
        _selectedPostId = null;
      });
    }
  }

  Future<void> _submit(List<SocialAccount> eligibleAccounts, SocialAccount? effectiveAccount) async {
    final name = _nameCtl.text.trim();
    if (name.isEmpty) {
      showError(context, 'Automation name is required.');
      return;
    }
    if (eligibleAccounts.isNotEmpty && effectiveAccount == null) {
      showError(context, 'Select a target account.');
      return;
    }

    final isLinkedIn = effectiveAccount?.platform == SocialPlatform.linkedin;
    final isYouTube = effectiveAccount?.platform == SocialPlatform.youtube;
    final supportsLike = !_inboundDmMode && !isYouTube;
    final supportsDm = !isLinkedIn && !isYouTube;
    final rawKeywords = _keywordsCtl.text
        .split(RegExp(r'[,\n]'))
        .map((k) => k.trim())
        .where((k) => k.isNotEmpty)
        .toList();

    final triggerType = _inboundDmMode
        ? 'dm_inbound'
        : (rawKeywords.isEmpty ? 'comment_any' : 'comment_keyword');

    final publicReply = _publicReplyCtl.text.trim();
    final dmTemplate = _dmTemplateCtl.text.trim();
    final shouldSendDm = supportsDm && (_inboundDmMode || _sendDm || _requireFollow);

    setState(() => _saving = true);
    final data = {
      'name': name,
      'projectId': widget.projectId,
      'socialAccountId': effectiveAccount?.id,
      'postId': _selectedMedia == null ? _selectedPostId : null,
      'platformMediaId': _selectedMedia?.id,
      'platformMediaPermalink': _selectedMedia?.permalink,
      'platformMediaThumbnail': (_selectedMedia?.thumbnailUrl?.startsWith('https://') ?? false)
          ? _selectedMedia!.thumbnailUrl
          : null,
      'triggerType': triggerType,
      'triggerKeywords': rawKeywords,
      'matchMode': 'contains',
      'actionAutoLike': supportsLike && _autoLike,
      'actionPublicReplies': _inboundDmMode || publicReply.isEmpty ? [] : [publicReply],
      'actionSendDm': shouldSendDm,
      'actionDmTemplate': shouldSendDm ? dmTemplate : '',
      'actionDmDeliverableUrl': _deliverableUrlCtl.text.trim().isEmpty ? null : _deliverableUrlCtl.text.trim(),
      'requireFollow': !_inboundDmMode && supportsDm ? _requireFollow : false,
      'actionDmBeforeFollowTemplate': !_inboundDmMode && _requireFollow && _beforeFollowCtl.text.trim().isNotEmpty
          ? _beforeFollowCtl.text.trim()
          : null,
      'actionDmAfterFollowTemplate': !_inboundDmMode && _requireFollow && dmTemplate.isNotEmpty ? dmTemplate : null,
      'actionEnableAiAgent': true,
    };

    final rule = _isEditing
        ? await guarded(context, () => ref.read(socialApiProvider).updateEngagementRule(widget.editing!.id, data))
        : await guarded(context, () => ref.read(socialApiProvider).createEngagementRule(data));
    if (!mounted) return;
    setState(() => _saving = false);
    if (rule != null) {
      ref.read(optimisticEngagementRulesOverlayProvider(widget.projectId).notifier).applyUpsert(rule);
      showInfo(context, _isEditing ? 'Automation updated' : 'Automation created', color: AppTheme.success);
      ref.invalidate(engagementRulesProvider(widget.projectId));
      ref.invalidate(engagementStatsProvider(widget.projectId));
      if (_isEditing) {
        ref.invalidate(engagementRuleDetailProvider(widget.editing!.id));
      }
      Navigator.of(context).pop();
    }
  }

  Widget _buildSectionCard({
    required IconData icon,
    required String title,
    String? infoTopicId,
    required List<Widget> children,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: AppTheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (infoTopicId != null) AppInfoButton(topicId: infoTopicId),
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accountsAsync = ref.watch(projectAccountsProvider(widget.projectId));
    final allAccs = accountsAsync.valueOrNull ?? const <SocialAccount>[];
    final eligibleAccounts = allAccs
        .where((a) =>
            (a.projectId == widget.projectId || a.projectId == null) &&
            (a.platform == SocialPlatform.instagram ||
                a.platform == SocialPlatform.facebook ||
                a.platform == SocialPlatform.linkedin ||
                a.platform == SocialPlatform.youtube))
        .toList();
    final effectiveAccountId = eligibleAccounts.any((a) => a.id == _selectedAccountId)
        ? _selectedAccountId
        : eligibleAccounts.firstOrNull?.id;
    final effectiveAccount = eligibleAccounts.where((a) => a.id == effectiveAccountId).firstOrNull;
    final isLinkedIn = effectiveAccount?.platform == SocialPlatform.linkedin;
    final isYouTube = effectiveAccount?.platform == SocialPlatform.youtube;
    final supportsLike = !_inboundDmMode && !isYouTube;
    final supportsDm = !isLinkedIn && !isYouTube;

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.92),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 10, bottom: 8),
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: AppTheme.border, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          // Clean minimal header: title + close X only (no wand icon box or subtitle)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _isEditing ? 'Edit Automation' : 'New Automation',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: AppTheme.textPrimary),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, size: 22, color: AppTheme.textSecondary),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: AppTheme.border),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 16,
                bottom: MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildSectionCard(
                    icon: Icons.tune_rounded,
                    title: 'Target Account & Content',
                    infoTopicId: 'engagement_target_content',
                    children: [
                      TextField(
                        controller: _nameCtl,
                        decoration: fieldDecoration(
                          'Automation Name *',
                          hint: 'e.g. Blueprint Comment Funnel',
                          prefix: Icon(Icons.drive_file_rename_outline_rounded, size: 18, color: AppTheme.textSecondary),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Target Account *',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                      ),
                      const SizedBox(height: 6),
                      if (accountsAsync.isLoading)
                        const LinearProgressIndicator()
                      else if (eligibleAccounts.isEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: AppTheme.surface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppTheme.border),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.info_outline_rounded, size: 18, color: AppTheme.warning),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Connect an Instagram, Facebook, or LinkedIn account in Channels first.',
                                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: effectiveAccountId,
                          dropdownColor: AppTheme.surfaceElevated,
                          decoration: fieldDecoration('Select Account'),
                          items: [
                            for (final acc in eligibleAccounts)
                              DropdownMenuItem<String>(
                                value: acc.id,
                                child: Row(
                                  children: [
                                    PlatformBrandIcon(platform: acc.platform, size: 17),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '@${acc.username?.isNotEmpty == true ? acc.username! : acc.accountName}',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                          onChanged: (val) => setState(() {
                            _selectedAccountId = val;
                            _selectedMedia = null;
                          }),
                        ),
                      const SizedBox(height: 14),
                      // Simplified Target Post Picker: Pick existing post button only
                      if (_selectedMedia != null)
                        SelectedMediaCard(
                          item: _selectedMedia!,
                          onClear: () => setState(() {
                            _selectedMedia = null;
                            _selectedPostId = null;
                          }),
                        )
                      else
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(46),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () => _pickExistingPost(effectiveAccount),
                          icon: Icon(Icons.grid_view_rounded, size: 18, color: AppTheme.primary),
                          label: const Text('Pick existing post'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _buildSectionCard(
                    icon: Icons.sensors_rounded,
                    title: 'Trigger & Response',
                    infoTopicId: 'engagement_triggers',
                    children: [
                      Material(
                        color: AppTheme.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: AppTheme.border),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: SwitchListTile.adaptive(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                          value: _inboundDmMode,
                          activeTrackColor: AppTheme.primary,
                          title: Text(
                            'Inbound DMs Mode',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                          ),
                          subtitle: Text(
                            _inboundDmMode ? 'Triggers on incoming DMs' : 'Triggers on post comments',
                            style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                          ),
                          onChanged: (v) => setState(() => _inboundDmMode = v),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _keywordsCtl,
                        decoration: fieldDecoration(
                          'Trigger Keyword (Optional)',
                          hint: 'Leave blank to trigger on any comment or DM',
                          prefix: Icon(Icons.tag_rounded, size: 18, color: AppTheme.textSecondary),
                        ),
                      ),
                      if (!_inboundDmMode) ...[
                        if (supportsLike) ...[
                          const SizedBox(height: 12),
                          Material(
                            color: AppTheme.surface,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(color: AppTheme.border),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: SwitchListTile.adaptive(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                              value: _autoLike,
                              activeTrackColor: AppTheme.primary,
                              title: Text(
                                'Auto-Like Comment',
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                              ),
                              onChanged: (v) => setState(() => _autoLike = v),
                            ),
                          ),
                        ],
                        if (supportsDm) ...[
                          const SizedBox(height: 12),
                          Material(
                            color: AppTheme.surface,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(color: AppTheme.border),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: SwitchListTile.adaptive(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                              value: _sendDm,
                              activeTrackColor: AppTheme.primary,
                              title: Text(
                                'Auto-Send DM (Comment-to-DM)',
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                              ),
                              subtitle: Text(
                                'Automatically DM commenters privately',
                                style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                              ),
                              onChanged: (v) => setState(() => _sendDm = v),
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        TextField(
                          controller: _publicReplyCtl,
                          maxLines: 2,
                          decoration: fieldDecoration(
                            'Public Comment Reply (Optional)',
                            hint: 'Leave blank for AI reply based on comment and video title/caption',
                            prefix: Icon(Icons.chat_bubble_outline_rounded, size: 18, color: AppTheme.textSecondary),
                          ),
                        ),
                      ],
                      if (supportsDm) ...[
                        const SizedBox(height: 12),
                        TextField(
                          controller: _deliverableUrlCtl,
                          decoration: fieldDecoration(
                            'Deliverable / Link URL (Optional)',
                            hint: 'https://yoursite.com/resource',
                            prefix: Icon(Icons.link_rounded, size: 18, color: AppTheme.textSecondary),
                          ),
                        ),
                      ],
                      if (supportsDm && !_inboundDmMode) ...[
                        const SizedBox(height: 8),
                        Material(
                          color: AppTheme.surface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(color: _requireFollow ? AppTheme.primary.withValues(alpha: 0.45) : AppTheme.border),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: CheckboxListTile(
                            value: _requireFollow,
                            activeColor: AppTheme.primary,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: Text(
                              'Required Follow',
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                            ),
                            onChanged: (v) => setState(() => _requireFollow = v ?? false),
                          ),
                        ),
                        if (_requireFollow) ...[
                          const SizedBox(height: 10),
                          TextField(
                            controller: _beforeFollowCtl,
                            maxLines: 2,
                            decoration: fieldDecoration(
                              'Before-Follow Prompt (Optional)',
                              hint: 'Hey {name}, please follow {handle} first: {profile_link}',
                            ),
                          ),
                        ],
                      ],
                      // Show DM template field for Inbound DMs OR Comment-to-DM / Follow-Gate rules.
                      if (supportsDm && (_inboundDmMode || _sendDm || _requireFollow)) ...[
                        const SizedBox(height: 12),
                        TextField(
                          controller: _dmTemplateCtl,
                          maxLines: 3,
                          decoration: fieldDecoration(
                            _requireFollow && !_inboundDmMode ? 'After-Follow Reward DM (Optional)' : 'Direct Message (Optional)',
                            hint: 'Leave blank for AI reply using your offer and deliverable link',
                            prefix: Icon(Icons.mark_chat_unread_outlined, size: 18, color: AppTheme.textSecondary),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final token in ['{name}', '{handle}', '{link}'])
                              InkWell(
                                onTap: () => _insertToken(token, _dmTemplateCtl),
                                borderRadius: BorderRadius.circular(6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: AppTheme.surface,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: AppTheme.border),
                                  ),
                                  child: Text(
                                    '+ $token',
                                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: AppTheme.primary),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton.icon(
                      onPressed: _saving ? null : () => _submit(eligibleAccounts, effectiveAccount),
                      icon: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                            )
                          : const Icon(Icons.check_rounded, size: 20),
                      label: Text(
                        _saving
                            ? 'Saving Automation...'
                            : (_isEditing ? 'Update Automation' : 'Save Automation'),
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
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
}
