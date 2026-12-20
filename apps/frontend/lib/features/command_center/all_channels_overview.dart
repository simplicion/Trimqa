import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/universal_skeleton.dart';
import '../../data/models/platform.dart';
import '../../data/models/project.dart';
import '../workspace/analytics_tab.dart';
import 'cc_widgets.dart';
import 'channel_analytics_sheet.dart';

/// Unified All-Channels Overview & Intelligence Dashboard.
/// Consolidates macro workspace analytics, monthly script quotas, 24-hour AI agent intelligence,
/// cross-channel pipeline health, and direct operational shortcuts into a single cockpit.
class AllChannelsOverview extends ConsumerStatefulWidget {
  const AllChannelsOverview({
    super.key,
    required this.project,
    required this.onSelectPlatform,
  });

  final Project project;
  final ValueChanged<String> onSelectPlatform;

  @override
  ConsumerState<AllChannelsOverview> createState() => _AllChannelsOverviewState();
}

class _AllChannelsOverviewState extends ConsumerState<AllChannelsOverview> {
  Future<void> _handleRefresh() async {
    HapticFeedback.lightImpact();
    final range = ref.read(analyticsRangeProvider);
    final key = (widget.project.id, range);
    ref.invalidate(projectAnalyticsProvider(key));
    try {
      await ref.read(projectAnalyticsProvider(key).future);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final range = ref.watch(analyticsRangeProvider);
    final key = (widget.project.id, range);
    final data = ref.watch(projectAnalyticsProvider(key));
    final m = widget.project.metrics;
    final accounts = widget.project.socialAccounts;
    final attentionAccounts = accounts.where((a) => a.needsAttention).toList();

    return RefreshIndicator(
      onRefresh: _handleRefresh,
      child: ListView(
        key: const Key('cc-all-channels-list'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: [
          // ── Header & Subtitle ─────────────────────────────────────────────
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.project.name,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Cross-Channel Intelligence & Studio Analytics',
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // ── Critical Token Attention Alert Banner ─────────────────────────
          if (attentionAccounts.isNotEmpty) ...[
            _buildAttentionBanner(context, attentionAccounts),
            const SizedBox(height: 12),
          ],

          if (!data.hasValue && data.isLoading) ...[
            const Padding(
              padding: EdgeInsets.all(16),
              child: UniversalSkeleton(type: SkeletonType.metrics, itemCount: 6),
            ),
          ] else if (!data.hasValue && data.hasError) ...[
            ErrorView(
              error: data.error!,
              compact: true,
              onRetry: _handleRefresh,
            ),
          ] else ...[
            Builder(
              builder: (context) {
                final j = data.valueOrNull ?? const {};
                final a = jMap(j['analytics'] ?? j['data'] ?? j);
                final postsPublished = (a['postsPublished'] as num?)?.toInt() ?? 0;
                final postsCreated = (a['postsCreated'] as num?)?.toInt() ?? 0;
                final postsScheduledInRange = (a['postsScheduledInRange'] as num?)?.toInt() ?? 0;
                final postsScheduledUpcoming = (a['postsScheduledUpcoming'] as num?)?.toInt() ?? 0;
                final engagementActiveRules = (a['engagementActiveRules'] as num?)?.toInt() ?? 0;
                final engagementInteractionsInRange = (a['engagementInteractionsInRange'] as num?)?.toInt() ?? 0;

                // Inbox / Leads
                final conversations = (a['inboxConversations'] as num?)?.toInt() ?? 0;
                final unread = (a['inboxUnread'] as num?)?.toInt() ?? 0;
                final convertedLeads = (a['inboxConvertedToLeads'] as num?)?.toInt() ?? 0;

                // Platform distribution
                final platforms = <SocialPlatform, int>{};
                for (final p in SocialPlatform.values) {
                  final count = (a['published_${p.id}'] as num?)?.toInt() ?? 0;
                  if (count > 0) platforms[p] = count;
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── SECTION 1: Quick Operations Bar ─────────────────────
                    _buildQuickOperationsBar(context),
                    const SizedBox(height: 16),

                  // ── SECTION 2: Cross-Channel Pipeline KPIs ──────────────
                  AppSectionTitleBar(title: 'Publishing Pipeline ($range)', infoTopicId: 'agent_24h'),
                  Row(
                    children: [
                      Expanded(
                        child: _kpiCard(
                          'Published',
                          '$postsPublished',
                          Icons.rocket_launch_rounded,
                          AppTheme.success,
                          subtitle: '$postsCreated created',
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _kpiCard(
                          'Scheduled',
                          '$postsScheduledInRange',
                          Icons.calendar_today_rounded,
                          AppTheme.accentBlue,
                          subtitle: '$postsScheduledUpcoming queued',
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _kpiCard(
                          'Drafts',
                          '$postsCreated',
                          Icons.edit_note_rounded,
                          AppTheme.accent,
                          subtitle: '$postsScheduledUpcoming queued',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // ── SECTION 4: Publishing by Channel ────────────────────
                  AppSectionTitleBar(
                    title: 'Publishing by Channel',
                    infoTopicId: 'competitor_analyzer',
                    trailing: Text(
                      'Tap channel',
                      style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                    ),
                  ),
                  _buildChannelDistributionCard(
                    platforms: platforms,
                    totalPublished: postsPublished,
                    accounts: accounts,
                  ),
                  const SizedBox(height: 16),

                  // ── SECTION 4: Social CRM & Inbound Leads ───────────────
                  SectionHeader('Inquiries & Community Automation'),
                  SectionCard(
                    child: Column(
                      children: [
                        _metricRow('Total Conversations', '$conversations'),
                        const Divider(height: 16),
                        _metricRow(
                          'Unread Inbound Messages',
                          '$unread',
                          highlightColor: unread > 0 ? AppTheme.warning : null,
                        ),
                        const Divider(height: 16),
                        _metricRow(
                          'Converted to CRM Leads',
                          '$convertedLeads',
                          highlightColor: convertedLeads > 0 ? AppTheme.success : null,
                        ),
                        if (engagementActiveRules > 0) ...[
                          const Divider(height: 16),
                          _metricRow('Active AI Engagement Rules', '$engagementActiveRules'),
                        ],
                        if (engagementInteractionsInRange > 0) ...[
                          const Divider(height: 16),
                          _metricRow('AI Assisted Interactions', '$engagementInteractionsInRange', highlightColor: AppTheme.primary),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ],
        const SizedBox(height: 16),

          // ── SECTION 8: All-Time Project Summary ─────────────────
          SectionHeader('All-Time Project Summary'),
          SectionCard(
            child: Column(
              children: [
                _metricRow('Total posts', '${m.totalPosts}'),
                const Divider(height: 16),
                _metricRow('Published posts', '${m.publishedPosts}'),
                const Divider(height: 16),
                _metricRow('Scheduled posts', '${m.scheduledPosts}'),
                const Divider(height: 16),
                _metricRow('Outstanding tasks', '${m.outstandingTasks}'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Critical Token Attention Alert Banner ──────────────────────────────────
  Widget _buildAttentionBanner(BuildContext context, List<dynamic> accounts) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: AppDecorations.statusBanner(AppTheme.warning, radius: AppRadius.md),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: AppTheme.warning, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${accounts.length} Channel Token(s) Need Reauthorization',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppTheme.warning),
                ),
                const SizedBox(height: 2),
                Text(
                  'Refresh tokens to prevent automated posting disruptions.',
                  style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () => context.push('/projects/${widget.project.id}/accounts'),
            child: Text('Reconnect', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: AppTheme.warning)),
          ),
        ],
      ),
    );
  }

  // ── Quick Operations Bar ──────────────────────────────────────────────────
  Widget _buildQuickOperationsBar(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _actionButton(
            context,
            icon: Icons.add_circle_outline_rounded,
            label: 'New Post',
            onTap: () => context.push('/posts/new'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _actionButton(
            context,
            icon: Icons.calendar_month_rounded,
            label: 'Calendar',
            onTap: () => context.push('/projects/${widget.project.id}/calendar'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _actionButton(
            context,
            icon: Icons.forum_rounded,
            label: 'Inbox',
            onTap: () => context.push('/inbox'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _actionButton(
            context,
            icon: Icons.hub_rounded,
            label: 'Channels',
            onTap: () => context.push('/projects/${widget.project.id}/accounts'),
          ),
        ),
      ],
    );
  }

  Widget _actionButton(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: AppDecorations.elevatedCard(radius: AppRadius.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: AppTheme.primary),
            const SizedBox(height: 4),
            Text(
              label,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  // ── Channel Distribution Card ─────────────────────────────────────────────
  Widget _buildChannelDistributionCard({
    required Map<SocialPlatform, int> platforms,
    required int totalPublished,
    required List<dynamic> accounts,
  }) {
    const supportedChannelIds = {'instagram', 'linkedin', 'youtube', 'facebook'};
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final p in commandPlatforms.where((cp) => supportedChannelIds.contains(cp.id))) ...[
            Builder(builder: (context) {
              final sp = SocialPlatform.values.where((s) => s.id == p.id).firstOrNull;
              final count = sp != null ? (platforms[sp] ?? 0) : 0;
              final percent = totalPublished > 0 ? (count / totalPublished) : 0.0;
              final isConnected = accounts.any((a) => (a.platform.id ?? '') == p.id);

              return InkWell(
                borderRadius: AppRadius.smAll,
                onTap: () => showChannelAnalyticsSheet(
                  context,
                  platform: p.id,
                  projectId: widget.project.id,
                  projectName: widget.project.name,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(p.icon, size: 18, color: AppTheme.primary),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  p.label,
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  isConnected ? 'Connected' : 'Not linked',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: isConnected ? AppTheme.success : AppTheme.textMuted,
                                    fontWeight: isConnected ? FontWeight.w600 : FontWeight.normal,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            '$count posts',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                          const SizedBox(width: 6),
                          Icon(Icons.chevron_right_rounded, size: 16, color: AppTheme.textMuted),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: percent,
                          backgroundColor: AppTheme.surfaceElevated,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            sp?.color ?? AppTheme.primary,
                          ),
                          minHeight: 6,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _kpiCard(String label, String value, IconData icon, Color color, {String? subtitle}) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: AppDecorations.card(radius: AppRadius.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.5),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: TextStyle(fontSize: 10, color: AppTheme.textMuted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }

  Widget _metricRow(String label, String value, {Color? highlightColor}) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 14,
            color: highlightColor,
          ),
        ),
      ],
    );
  }
}
