import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../core/widgets/universal_skeleton.dart';
import '../../data/models/engagement_rule.dart';
import '../../data/models/platform.dart';
import '../../data/models/project.dart';
import '../../data/models/social_account.dart';
import '../posts/post_providers.dart';
import 'account_media_picker.dart';
import 'accounts_tab.dart';

final engagementRulesProvider = FutureProvider.autoDispose.family<List<EngagementRule>, String>((ref, projectId) {
  return ref.watch(socialApiProvider).listEngagementRules(projectId: projectId);
});

final engagementStatsProvider = FutureProvider.autoDispose.family<EngagementStats, String>((ref, projectId) {
  return ref.watch(socialApiProvider).getEngagementStats(projectId: projectId);
});

/// 180 Engagement Automation Tab for Projects
class EngagementTab extends ConsumerWidget {
  const EngagementTab({super.key, required this.project});
  final Project project;

  void _openCreateRuleSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _EngagementRuleFormSheet(projectId: project.id),
    );
  }

  void _openDryRunSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _DryRunTesterSheet(projectId: project.id),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rulesAsync = ref.watch(engagementRulesProvider(project.id));
    final statsAsync = ref.watch(engagementStatsProvider(project.id));
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openCreateRuleSheet(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New Automation'),
        backgroundColor: AppTheme.primary,
        foregroundColor: Colors.white,
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(engagementRulesProvider(project.id));
          ref.invalidate(engagementStatsProvider(project.id));
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
          children: [
            statsAsync.when(
              data: (stats) => _buildStatsRow(context, stats),
              loading: () => const SizedBox(height: 84, child: UniversalSkeleton(type: SkeletonType.metrics)),
              error: (err, _) => ErrorView(
                error: err,
                compact: true,
                onRetry: () => ref.invalidate(engagementStatsProvider(project.id)),
              ),
            ),
            const SizedBox(height: 20),
            SectionHeader(
              'Automations',
              trailing: TextButton.icon(
                onPressed: () => _openDryRunSheet(context),
                icon: Icon(Icons.science_rounded, size: 16, color: AppTheme.primary),
                label: Text('Test Matcher', style: TextStyle(fontSize: 12, color: AppTheme.primary)),
              ),
            ),
            const SizedBox(height: 8),
            rulesAsync.when(
              data: (rules) {
                if (rules.isEmpty) {
                  return EmptyView(
                    icon: Icons.auto_fix_high_rounded,
                    title: 'No Automations Yet',
                    message: 'Create a comment or DM automation rule to reply and capture leads automatically.',
                    actionLabel: 'Create Automation',
                    onAction: () => _openCreateRuleSheet(context),
                  );
                }
                return ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: rules.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, i) => _RuleCard(rule: rules[i], projectId: project.id),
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

  Widget _buildStatsRow(BuildContext context, EngagementStats stats) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.insights_rounded, color: AppTheme.primary, size: 20),
              const SizedBox(width: 8),
              Text(
                'Automation Summary',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _metricTile(
                  'Automations',
                  '${stats.totalAutomations}',
                  Icons.auto_fix_high_rounded,
                  AppTheme.primary,
                ),
              ),
              Expanded(
                child: _metricTile(
                  'DMs Sent',
                  '${stats.totalDmsSent}',
                  Icons.send_rounded,
                  AppTheme.primary,
                ),
              ),
              Expanded(
                child: _metricTile(
                  'Comment Likes',
                  '${stats.totalLiked}',
                  Icons.favorite_rounded,
                  AppTheme.primary,
                ),
              ),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => context.push('/projects/${project.id}/leads'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: _metricTile(
                      'Leads',
                      '${stats.totalLeadsGenerated}',
                      Icons.person_pin_rounded,
                      AppTheme.success,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metricTile(String label, String value, IconData icon, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(height: 4),
        Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
        ),
      ],
    );
  }
}

class _RuleCard extends ConsumerWidget {
  const _RuleCard({required this.rule, required this.projectId});
  final EngagementRule rule;
  final String projectId;

  String _formatTriggerLabel() {
    if (rule.triggerType == 'comment_any') return 'Any Comment';
    if (rule.triggerType == 'dm_inbound') return 'Inbound DM';
    return 'Keyword Match';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(allAccountsProvider).valueOrNull ?? const <SocialAccount>[];
    final linkedAccount = rule.socialAccountId == null
        ? null
        : accounts.where((a) => a.id == rule.socialAccountId).firstOrNull;
    final isSpecificPost = rule.postId != null || rule.platformMediaId != null;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: rule.isActive ? AppTheme.primary.withValues(alpha: 0.35) : AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (linkedAccount != null)
                PlatformBrandIcon(platform: linkedAccount.platform, size: 20)
              else
                Icon(Icons.auto_fix_high_rounded, color: rule.isActive ? AppTheme.primary : AppTheme.textSecondary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  rule.name,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Switch.adaptive(
                value: rule.isActive,
                activeTrackColor: AppTheme.primary,
                onChanged: (_) async {
                  await ref.read(socialApiProvider).toggleEngagementRule(rule.id);
                  ref.invalidate(engagementRulesProvider(projectId));
                  ref.invalidate(engagementStatsProvider(projectId));
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              if (linkedAccount != null)
                _scopePill(
                  '@${linkedAccount.username?.isNotEmpty == true ? linkedAccount.username! : linkedAccount.accountName}',
                  AppTheme.primary,
                ),
              _scopePill(
                isSpecificPost ? 'Specific Video / Post' : 'All Videos & Posts',
                isSpecificPost ? AppTheme.accent : AppTheme.textSecondary,
              ),
              _scopePill(_formatTriggerLabel(), AppTheme.textPrimary),
            ],
          ),
          if (rule.triggerType == 'comment_keyword' && rule.triggerKeywords.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final kw in rule.triggerKeywords)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '# $kw',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.primary),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (rule.actionAutoLike)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.favorite_rounded, size: 14, color: AppTheme.accent),
                    const SizedBox(width: 4),
                    Text('Auto-Like', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                  ],
                ),
              if (rule.actionSendDm)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.chat_bubble_rounded, size: 14, color: AppTheme.accent),
                    const SizedBox(width: 4),
                    Text(
                      rule.actionDmTemplate.trim().isEmpty ? 'AI DM Reply' : 'Auto-DM',
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              if (rule.requireFollow)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.person_add_alt_1_rounded, size: 14, color: AppTheme.primary),
                    const SizedBox(width: 4),
                    Text('Required Follow', style: TextStyle(fontSize: 12, color: AppTheme.primary, fontWeight: FontWeight.w600)),
                  ],
                ),
            ],
          ),
          if (rule.actionDmDeliverableUrl != null && rule.actionDmDeliverableUrl!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.link_rounded, size: 14, color: AppTheme.textSecondary),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    rule.actionDmDeliverableUrl!,
                    style: TextStyle(fontSize: 11, color: AppTheme.textSecondary, decoration: TextDecoration.underline),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],
          Divider(height: 20, color: AppTheme.borderSubtle),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  '${rule.totalDmsSent} DMs sent · ${rule.totalLiked} likes',
                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                icon: Icon(Icons.delete_outline_rounded, size: 18, color: AppTheme.error),
                onPressed: () async {
                  final ok = await confirm(
                    context,
                    title: 'Delete automation?',
                    message: 'This automation rule will be permanently deleted.',
                    action: 'Delete',
                  );
                  if (ok) {
                    await ref.read(socialApiProvider).deleteEngagementRule(rule.id);
                    ref.invalidate(engagementRulesProvider(projectId));
                    ref.invalidate(engagementStatsProvider(projectId));
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _scopePill(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: AppTheme.border),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: color),
        ),
      );
}

class _EngagementRuleFormSheet extends ConsumerStatefulWidget {
  const _EngagementRuleFormSheet({required this.projectId});
  final String projectId;

  @override
  ConsumerState<_EngagementRuleFormSheet> createState() => _EngagementRuleFormSheetState();
}

class _EngagementRuleFormSheetState extends ConsumerState<_EngagementRuleFormSheet> {
  final _nameCtl = TextEditingController();
  final _postSearchCtl = TextEditingController();
  final _keywordsCtl = TextEditingController();
  final _dmTemplateCtl = TextEditingController();
  final _deliverableUrlCtl = TextEditingController();
  final _publicReplyCtl = TextEditingController();
  final _beforeFollowCtl = TextEditingController();

  String _postSearch = '';
  bool _inboundDmMode = false; // OFF = comments, ON = inbound DMs
  bool _requireFollow = false;
  String? _selectedAccountId;
  String? _selectedPostId;
  AccountMediaItem? _selectedMedia;
  bool _autoLike = true;
  bool _saving = false;

  @override
  void dispose() {
    _nameCtl.dispose();
    _postSearchCtl.dispose();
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
      'actionAutoLike': _inboundDmMode ? false : _autoLike,
      'actionPublicReplies': _inboundDmMode || publicReply.isEmpty ? [] : [publicReply],
      'actionSendDm': isLinkedIn ? false : true,
      'actionDmTemplate': dmTemplate,
      'actionDmDeliverableUrl': _deliverableUrlCtl.text.trim().isEmpty ? null : _deliverableUrlCtl.text.trim(),
      'requireFollow': !_inboundDmMode && !isLinkedIn ? _requireFollow : false,
      'actionDmBeforeFollowTemplate': !_inboundDmMode && _requireFollow && _beforeFollowCtl.text.trim().isNotEmpty
          ? _beforeFollowCtl.text.trim()
          : null,
      'actionDmAfterFollowTemplate': !_inboundDmMode && _requireFollow && dmTemplate.isNotEmpty ? dmTemplate : null,
      'actionEnableAiAgent': true,
    };

    final rule = await guarded(context, () => ref.read(socialApiProvider).createEngagementRule(data));
    if (!mounted) return;
    setState(() => _saving = false);
    if (rule != null) {
      showInfo(context, 'Automation created', color: AppTheme.success);
      ref.invalidate(engagementRulesProvider(widget.projectId));
      ref.invalidate(engagementStatsProvider(widget.projectId));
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
    final accountsAsync = ref.watch(allAccountsProvider);
    final postsAsync = ref.watch(projectPostsProvider(PostQuery(projectId: widget.projectId)));

    final allAccs = accountsAsync.valueOrNull ?? const <SocialAccount>[];
    final eligibleAccounts = allAccs
        .where((a) =>
            (a.projectId == widget.projectId || a.projectId == null) &&
            (a.platform == SocialPlatform.instagram ||
                a.platform == SocialPlatform.facebook ||
                a.platform == SocialPlatform.linkedin))
        .toList();
    final effectiveAccountId = eligibleAccounts.any((a) => a.id == _selectedAccountId)
        ? _selectedAccountId
        : eligibleAccounts.firstOrNull?.id;
    final effectiveAccount = eligibleAccounts.where((a) => a.id == effectiveAccountId).firstOrNull;
    final isLinkedIn = effectiveAccount?.platform == SocialPlatform.linkedin;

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
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppTheme.primary.withValues(alpha: 0.3)),
                  ),
                  child: Icon(Icons.auto_fix_high_rounded, color: AppTheme.primary, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'New Automation',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textPrimary),
                      ),
                      Text(
                        'Set account, trigger, and reply actions',
                        style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, size: 20, color: AppTheme.textSecondary),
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
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Target Video / Post',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () => _pickExistingPost(effectiveAccount),
                            icon: Icon(Icons.grid_view_rounded, size: 15, color: AppTheme.primary),
                            label: Text('Pick existing post', style: TextStyle(fontSize: 12, color: AppTheme.primary)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (_selectedMedia != null)
                        SelectedMediaCard(item: _selectedMedia!, onClear: () => setState(() => _selectedMedia = null))
                      else
                        postsAsync.when(
                          data: (posts) {
                            final q = _postSearch.trim().toLowerCase();
                            final filtered = q.isEmpty
                                ? posts
                                : posts.where((p) {
                                    final t = (p.title ?? '').toLowerCase();
                                    final c = p.content.toLowerCase();
                                    return t.contains(q) || c.contains(q);
                                  }).toList();
                            final currentValue = filtered.any((p) => p.id == _selectedPostId) ? _selectedPostId : null;
                            return Column(
                              children: [
                                TextField(
                                  controller: _postSearchCtl,
                                  onChanged: (v) => setState(() => _postSearch = v),
                                  decoration: fieldDecoration(
                                    'Search videos & posts',
                                    hint: 'Filter by title or caption',
                                    prefix: const Icon(Icons.search_rounded, size: 18),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                DropdownButtonFormField<String?>(
                                  isExpanded: true,
                                  initialValue: currentValue,
                                  dropdownColor: AppTheme.surfaceElevated,
                                  decoration: fieldDecoration(
                                    'Select Video / Post',
                                    prefix: Icon(Icons.video_collection_outlined, size: 18, color: AppTheme.accent),
                                  ),
                                  items: [
                                    const DropdownMenuItem<String?>(
                                      value: null,
                                      child: Text('All Videos & Posts'),
                                    ),
                                    for (final post in filtered)
                                      DropdownMenuItem<String?>(
                                        value: post.id,
                                        child: Text(
                                          (post.title != null && post.title!.isNotEmpty)
                                              ? post.title!
                                              : post.content,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                  ],
                                  onChanged: (val) => setState(() => _selectedPostId = val),
                                ),
                              ],
                            );
                          },
                          loading: () => const LinearProgressIndicator(),
                          error: (_, _) => DropdownButtonFormField<String?>(
                            initialValue: null,
                            items: const [DropdownMenuItem(value: null, child: Text('All Videos & Posts'))],
                            onChanged: (_) {},
                          ),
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
                      const SizedBox(height: 12),
                      TextField(
                        controller: _deliverableUrlCtl,
                        decoration: fieldDecoration(
                          'Deliverable / Link URL (Optional)',
                          hint: 'https://yoursite.com/resource',
                          prefix: Icon(Icons.link_rounded, size: 18, color: AppTheme.textSecondary),
                        ),
                      ),
                      if (!isLinkedIn && !_inboundDmMode) ...[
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
                      if (!isLinkedIn) ...[
                        const SizedBox(height: 12),
                        TextField(
                          controller: _dmTemplateCtl,
                          maxLines: 3,
                          decoration: fieldDecoration(
                            'Direct Message (Optional)',
                            hint: 'Leave blank for AI reply using video title, caption, and deliverable link',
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
                        _saving ? 'Saving Automation...' : 'Save Automation',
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

class _DryRunTesterSheet extends ConsumerStatefulWidget {
  const _DryRunTesterSheet({required this.projectId});
  final String projectId;

  @override
  ConsumerState<_DryRunTesterSheet> createState() => _DryRunTesterSheetState();
}

class _DryRunTesterSheetState extends ConsumerState<_DryRunTesterSheet> {
  final _commentCtl = TextEditingController(text: 'Can you send me the free blueprint please?');
  String _selectedPlatform = 'instagram';
  bool _testing = false;
  Map<String, dynamic>? _testResult;

  @override
  void dispose() {
    _commentCtl.dispose();
    super.dispose();
  }

  Future<void> _runSimulation() async {
    final text = _commentCtl.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final res = await guarded(
      context,
      () => ref.read(socialApiProvider).testEngagementMatch(
            platform: _selectedPlatform,
            text: text,
            senderHandle: 'prospect_jane',
          ),
    );
    if (mounted) {
      setState(() {
        _testing = false;
        _testResult = res;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final matched = _testResult != null && _testResult!['matched'] == true;
    final rule = _testResult?['rule'] as Map<String, dynamic>?;
    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.9),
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
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 8,
                bottom: MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.science_rounded, color: AppTheme.primary, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Test Automation Matcher',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textPrimary),
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close_rounded, size: 20, color: AppTheme.textSecondary),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final p in ['instagram', 'facebook', 'youtube', 'linkedin'])
                        ChoiceChip(
                          label: Text(p[0].toUpperCase() + p.substring(1)),
                          selected: _selectedPlatform == p,
                          selectedColor: AppTheme.primary.withValues(alpha: 0.15),
                          onSelected: (_) => setState(() => _selectedPlatform = p),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _commentCtl,
                    maxLines: 2,
                    decoration: fieldDecoration('Sample Incoming Comment', hint: 'e.g. Can you send me the blueprint?'),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton.icon(
                      onPressed: _testing ? null : _runSimulation,
                      icon: _testing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                            )
                          : const Icon(Icons.play_arrow_rounded),
                      label: Text(_testing ? 'Evaluating...' : 'Run Simulation'),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_testResult != null)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: matched ? AppTheme.success.withValues(alpha: 0.1) : AppTheme.error.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: matched ? AppTheme.success.withValues(alpha: 0.4) : AppTheme.error.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                matched ? Icons.check_circle_rounded : Icons.cancel_rounded,
                                color: matched ? AppTheme.success : AppTheme.error,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  matched ? 'Matched: ${rule?['name'] ?? 'Active Rule'}' : 'No Rule Matched',
                                  style: TextStyle(fontWeight: FontWeight.bold, color: matched ? AppTheme.success : AppTheme.error),
                                ),
                              ),
                            ],
                          ),
                          if (matched && rule != null) ...[
                            const SizedBox(height: 10),
                            if (rule['actionAutoLike'] == true)
                              Text('Auto-Like enabled', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                            if (rule['actionPublicReplies'] is List && (rule['actionPublicReplies'] as List).isNotEmpty)
                              Text(
                                'Public Reply: "${(rule['actionPublicReplies'] as List).first}"',
                                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                              ),
                            if (rule['actionSendDm'] == true)
                              Text(
                                rule['actionDmTemplate'] != null && rule['actionDmTemplate'].toString().trim().isNotEmpty
                                    ? 'DM: "${rule['actionDmTemplate']}"'
                                    : 'DM: AI contextual reply enabled',
                                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                              ),
                          ],
                        ],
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