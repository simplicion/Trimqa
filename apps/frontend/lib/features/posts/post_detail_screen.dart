import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/providers.dart';
import '../../core/services/install_referrer_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/audit_timestamps.dart';
import '../../core/util/poll_backoff.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../data/models/platform.dart';
import '../../data/models/social_account.dart';
import '../../data/models/social_post.dart';
import '../../data/models/user_assisted_publish_package.dart';
import '../projects/project_provider.dart';
import 'finish_publishing_sheet.dart';
import 'platform_post_preview.dart';
import 'publish_status.dart';
import 'post_providers.dart';

Future<void> openExternal(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    if (context.mounted) showError(context, 'Could not open $url');
  }
}

void _showPostPreview(BuildContext context, SocialPost post) {
  final captionsMap = <SocialPlatform, String>{};
  final titlesMap = <SocialPlatform, String>{};
  final formatsMap = <SocialPlatform, String>{};
  final handlesMap = <SocialPlatform, String>{};
  for (final v in post.variants) {
    if (v.customContent != null && v.customContent!.trim().isNotEmpty) captionsMap[v.platform] = v.customContent!;
    if (v.platformMeta['title'] != null) titlesMap[v.platform] = v.platformMeta['title'].toString();
    final fmt = v.platformMeta['format']?.toString() ?? (v.platformMeta['isShort'] == true ? 'short' : null);
    if (fmt != null) formatsMap[v.platform] = fmt;
    final h = v.username ?? v.accountName;
    if (h != null && h.isNotEmpty) handlesMap[v.platform] = h;
  }

  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surface,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.88,
      maxChildSize: 0.95,
      builder: (_, scroll) => SingleChildScrollView(
        controller: scroll,
        padding: const EdgeInsets.only(bottom: 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            const Center(child: AppSheetGrabHandle()),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Icon(Icons.devices_rounded, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('Preview', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  ),
                ],
              ),
            ),
            PlatformPostPreview(
              caption: post.content,
              title: post.title,
              hook: post.hook,
              mediaUrls: post.mediaUrls.isNotEmpty ? post.mediaUrls : [if (post.finalVideoUrl != null) post.finalVideoUrl!],
              thumbnailUrl: post.thumbnailUrl,
              mediaType: post.mediaType,
              selectedPlatform: post.platforms.firstOrNull ?? SocialPlatform.instagram,
              enabledPlatforms: post.platforms.isNotEmpty ? post.platforms : null,
              showPlatformSwitcher: false,
              accountName: post.accountName ?? post.projectName,
              firstComment: post.firstComment,
              platformCaptions: captionsMap,
              platformTitles: titlesMap,
              platformFormats: formatsMap,
              platformHandles: handlesMap,
            ),
          ],
        ),
      ),
    ),
  );
}

/// A single post: content, variants, publishing state, review comments, footage and editing.
class PostDetailScreen extends ConsumerWidget {
  const PostDetailScreen({super.key, required this.postId});
  final String postId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final post = ref.watch(postDetailProvider(postId));
    return Scaffold(
      appBar: AppBar(
        title: Text(post.valueOrNull?.displayTitle ?? 'Post', overflow: TextOverflow.ellipsis),
        actions: [
          if (post.hasValue) ...[
            IconButton(
              tooltip: 'Share smart link',
              icon: const Icon(Icons.share_rounded),
              onPressed: () {
                final p = post.value!;
                ShareLinkHelper.shareTarget(
                  context: context,
                  ref: ref,
                  targetType: 'post_preview',
                  targetId: p.id,
                  title: p.displayTitle,
                  subtitle: p.content,
                  previewImageUrl: p.thumbnailUrl ?? p.mediaUrls.firstOrNull,
                  mediaUrl: p.finalVideoUrl,
                );
              },
            ),
            IconButton(
              tooltip: 'Platform Preview',
              icon: Icon(Icons.remove_red_eye_rounded),
              onPressed: () => _showPostPreview(context, post.value!),
            ),
            IconButton(
              tooltip: 'Edit',
              icon: Icon(Icons.edit_rounded),
              onPressed: () => context.push('/posts/$postId/edit'),
            ),
            if (post.value!.status != PostStatus.publishing)
              IconButton(
                tooltip: 'Delete post',
                icon: Icon(Icons.delete_outline_rounded),
                onPressed: () async {
                  final p = post.value!;
                  final ok = await confirm(
                    context,
                    title: 'Delete post?',
                    message: 'Remove "${p.displayTitle}"${p.status == PostStatus.scheduled ? ' and cancel its scheduled publish' : ''}?',
                    action: 'Delete',
                    destructive: true,
                  );
                  if (!ok || !context.mounted) return;
                  try {
                    await ref.read(socialApiProvider).deletePost(p.id);
                    ref.invalidate(projectPostsProvider);
                    if (p.projectId != null) {
                      ref.invalidate(projectDashboardProvider(p.projectId!));
                      ref.invalidate(projectActivityProvider(p.projectId!));
                    }
                    if (context.mounted) {
                      showSuccess(context, 'Post deleted');
                      context.pop();
                    }
                  } catch (e) {
                    if (context.mounted) showError(context, 'Could not delete post: ${errorText(e)}');
                  }
                },
              ),
          ],
        ],
      ),
      body: AsyncBody<SocialPost>(
        value: post,
        onRetry: () => ref.invalidate(postDetailProvider(postId)),
        builder: (p) => RefreshIndicator(
          onRefresh: () async => ref.invalidate(postDetailProvider(postId)),
          child: _PostBody(post: p),
        ),
      ),
    );
  }
}

class _PostBody extends ConsumerStatefulWidget {
  const _PostBody({required this.post});
  final SocialPost post;

  @override
  ConsumerState<_PostBody> createState() => _PostBodyState();
}

class _PostBodyState extends ConsumerState<_PostBody> {
  String? _busy;
  /// Platforms of a publish request in flight (shown as live rows).
  List<SocialPlatform>? _publishing;
  Timer? _poll;
  int _polls = 0;

  SocialPost get p => widget.post;

  /// Instagram/Facebook videos finish processing after the request returns: keep reloading until they settle.
  bool get _inFlight =>
      p.status == PostStatus.publishing || p.variants.any((v) => v.status == 'publishing' || v.status == 'processing');

  @override
  void initState() {
    super.initState();
    _schedulePoll();
  }

  @override
  void didUpdateWidget(covariant _PostBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedulePoll();
  }

  void _schedulePoll() {
    _poll?.cancel();
    if (!_inFlight) {
      _polls = 0;
      return;
    }
    _poll = Timer(pollDelay(_polls++), () {
      if (mounted) _refresh();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void _refresh() {
    ref.refreshPost(p.id, projectId: p.projectId);
    if (p.projectId != null) ref.refreshProjectData(p.projectId!);
  }

  Future<void> _run(String label, Future<void> Function() action) async {
    if (_busy != null) return;
    HapticFeedback.selectionClick();
    setState(() => _busy = label);
    try {
      await guarded(context, action);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _openCentralizedManualPublishSheet() async {
    final videoUrl = p.finalVideoUrl ?? p.mediaUrls.where((u) => u.endsWith('.mp4')).firstOrNull ?? p.mediaUrls.firstOrNull;

    final Map<SocialPlatform, UniversalPlatformPayload> payloads = {};
    for (final v in p.variants) {
      payloads[v.platform] = UniversalPlatformPayload(
        platform: v.platform,
        caption: v.customContent?.isNotEmpty == true ? v.customContent! : p.content,
        title: v.platformMeta['title']?.toString() ?? p.title,
        mediaPath: videoUrl,
        projectId: p.projectId,
      );
    }

    final package = UserAssistedPublishPackage(
      id: p.id,
      projectId: p.projectId ?? '',
      calendarItemId: p.calendarPieceId,
      mediaPath: videoUrl,
      title: p.title,
      caption: p.content,
      platformPayloads: payloads,
    );

    await showModalBottomSheet<void>(
      context: context,
    useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CentralizedManualPublishSheet(
        package: package,
        targetPlatforms: p.platforms.toSet(), // Show all platforms if they open the hub!
        onStatusUpdated: (platform, status) => _refresh(),
      ),
    );
    _refresh();
  }

  Future<bool> _pickAccountForPlatform(SocialPlatform platform) async {
    final api = ref.read(socialApiProvider);
    List<SocialAccount> accounts = [];
    try {
      accounts = await api.listAccounts(projectId: p.projectId);
      accounts = accounts.where((a) => a.platform == platform && a.isActive).toList();
    } catch (e) {
      if (mounted) showError(context, 'Could not fetch accounts: $e');
      return false;
    }

    if (!mounted) return false;

    if (accounts.isEmpty) {
      final connect = await AppBottomSheet.show<bool>(
        context: context,
        title: 'No ${platform.label} Account Connected',
        icon: Icon(Icons.account_circle_outlined, color: AppTheme.warning, size: 22),
        actionsBuilder: (sheetCtx) => [
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: AppTheme.border),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.pop(sheetCtx, false),
            child: const Text('Cancel'),
          ),
          const SizedBox(width: 12),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.pop(sheetCtx, true),
            child: const Text('Go to Accounts'),
          ),
        ],
        child: Text(
          'No active ${platform.label} account is connected to this project. Would you like to connect one in Workspace Settings?',
          style: TextStyle(fontSize: 14, color: AppTheme.textSecondary, height: 1.5),
        ),
      );
      if (connect == true && mounted && p.projectId != null) {
        context.push('/projects/${p.projectId}/accounts');
      }
      return false;
    }

    final variant = p.variants.where((v) => v.platform == platform).firstOrNull;
    final currentAccountId = variant?.socialAccountId;

    final selected = await showModalBottomSheet<SocialAccount>(
      context: context,
    useRootNavigator: true,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(color: AppTheme.border, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: platform.color.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(platform.icon, color: platform.color, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Choose ${platform.label} Account', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                        Text('Multiple accounts connected; select destination', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: accounts.length,
                  separatorBuilder: (c, i) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final acc = accounts[idx];
                    final isCurrent = acc.id == currentAccountId;
                    return ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(color: isCurrent ? platform.color : AppTheme.border),
                      ),
                      tileColor: isCurrent ? platform.color.withValues(alpha: 0.1) : AppTheme.surface,
                      leading: CircleAvatar(
                        backgroundColor: platform.color.withValues(alpha: 0.2),
                        foregroundImage: acc.profileImageUrl != null ? NetworkImage(acc.profileImageUrl!) : null,
                        child: Text(acc.accountName.isNotEmpty ? acc.accountName[0].toUpperCase() : '?'),
                      ),
                      title: Row(
                        children: [
                          Flexible(child: Text(acc.accountName, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14), overflow: TextOverflow.ellipsis)),
                          if (acc.isDefault) ...[
                            const SizedBox(width: 6),
                            StatusChip(label: 'DEFAULT', color: AppTheme.primary),
                          ],
                        ],
                      ),
                      subtitle: acc.username != null ? Text('@${acc.username}', style: const TextStyle(fontSize: 12)) : null,
                      trailing: isCurrent ? Icon(Icons.check_circle_rounded, color: platform.color) : Icon(Icons.chevron_right_rounded, color: AppTheme.textMuted),
                      onTap: () => Navigator.pop(ctx, acc),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (selected == null || !mounted) return false;

    setState(() => _busy = 'assign');
    try {
      await api.assignVariantAccount(p.id, platform.id, selected.id);
      _refresh();
      if (mounted) {
        showInfo(context, '${selected.accountName} assigned for ${platform.label}', color: AppTheme.success);
      }
      return true;
    } catch (e) {
      if (mounted) showError(context, 'Failed to assign account: $e');
      return false;
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _publish() => _run('publish', () async {
        final unpublishedPlatforms = p.variants
            .where((v) => v.status != 'published' && v.status != 'delivered')
            .map((v) => v.platform)
            .toList();
        if (p.variants.isNotEmpty && unpublishedPlatforms.isEmpty) {
          showInfo(context, 'Already published on all selected platforms. Edit post to add another platform.', color: AppTheme.warning);
          return;
        }
        final api = ref.read(socialApiProvider);
        final assistedPlatforms = (unpublishedPlatforms.isEmpty ? p.platforms : unpublishedPlatforms).where((pl) => pl.isUserAssisted).toList();
        final apiPlatforms = (unpublishedPlatforms.isEmpty ? p.platforms : unpublishedPlatforms).where((pl) => !pl.isUserAssisted).toList();

        if (apiPlatforms.isEmpty && assistedPlatforms.isNotEmpty) {
          await _openCentralizedManualPublishSheet();
          return;
        }

        // Action Sheet for Dual-Mode Choice
        final mode = await showModalBottomSheet<String>(
          context: context,
    useRootNavigator: true,
          backgroundColor: AppTheme.surfaceElevated,
          builder: (ctx) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Publishing Mode', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                ),
                ListTile(
                  leading: Icon(Icons.flash_on_rounded, color: AppTheme.primary),
                  title: Text('Auto-Publish (1-Click)'),
                  subtitle: Text('Post automatically via API to connected platforms.'),
                  onTap: () => Navigator.pop(ctx, 'auto'),
                ),
                ListTile(
                  leading: Icon(Icons.pan_tool_alt_rounded, color: AppTheme.accentBlue),
                  title: Text('Manual Pre-filled Post'),
                  subtitle: Text('Open centralized manual hub to post manually.'),
                  onTap: () => Navigator.pop(ctx, 'manual'),
                ),
                SizedBox(height: 8),
              ],
            ),
          ),
        );

        if (mode == null) return;
        if (mode == 'manual') {
          await _openCentralizedManualPublishSheet();
          return;
        }

        final readiness = await api.validatePublish(p.id);
        if (!mounted) return;
        if (!readiness.isReady) {
          // Check if failure is due to multiple accounts needing a selection
          final multiAccountIssues = readiness.issues.where((i) =>
              i.toLowerCase().contains('several') && i.toLowerCase().contains('accounts are connected')).toList();

          if (multiAccountIssues.isNotEmpty) {
            final platformsNeedingSelection = p.platforms.where((pl) =>
                multiAccountIssues.any((issue) =>
                    issue.toLowerCase().contains(pl.id.toLowerCase()) ||
                    issue.toLowerCase().contains(pl.label.toLowerCase()))).toList();

            if (platformsNeedingSelection.isNotEmpty) {
              if (platformsNeedingSelection.length == 1) {
                // Single platform needs choice: directly open account picker
                final chosen = await _pickAccountForPlatform(platformsNeedingSelection.first);
                if (chosen && mounted) {
                  final proceed = await confirm(
                    context,
                    title: 'Account Selected',
                    message: 'Account assigned successfully. Would you like to proceed with publishing now?',
                    action: 'Publish Now',
                  );
                  if (proceed && mounted) {
                    _publish();
                  }
                }
                return;
              } else {
                // Multiple platforms need choice: show smart actionable bottom sheet
                await AppBottomSheet.show<void>(
                  context: context,
                  title: 'Account Selection Required',
                  icon: Icon(Icons.switch_account_rounded, color: AppTheme.primary, size: 22),
                  actionsBuilder: (sheetCtx) => [
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: AppTheme.border),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: () => Navigator.pop(sheetCtx),
                      child: const Text('Cancel'),
                    ),
                  ],
                  builder: (ctx) => Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Multiple accounts are connected for these platforms. Please choose which account to use:',
                        style: TextStyle(fontSize: 14, color: AppTheme.textSecondary),
                      ),
                      const SizedBox(height: 16),
                      for (final pl in platformsNeedingSelection)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              minimumSize: const Size.fromHeight(46),
                              backgroundColor: pl.color.withValues(alpha: 0.15),
                              foregroundColor: pl.color,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            icon: Icon(pl.icon, size: 18),
                            label: Text('Select ${pl.label} Account'),
                            onPressed: () {
                              Navigator.pop(ctx);
                              _pickAccountForPlatform(pl);
                            },
                          ),
                        ),
                    ],
                  ),
                );
                return;
              }
            }
          }

          await AppBottomSheet.show<void>(
            context: context,
            title: 'Not ready to publish',
            icon: Icon(Icons.error_outline_rounded, color: AppTheme.error, size: 22),
            actionsBuilder: (sheetCtx) => [
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(80, 44),
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () => Navigator.pop(sheetCtx),
                child: const Text('OK', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ],
            child: Text(
              readiness.issues.isEmpty
                  ? 'The server reported the post is not ready.'
                  : '• ${readiness.issues.join('\n• ')}',
              style: TextStyle(fontSize: 14, color: AppTheme.textSecondary, height: 1.5),
            ),
          );
          return;
        }
        final warn = readiness.warnings.isEmpty ? '' : '\n\nHeads up:\n• ${readiness.warnings.join('\n• ')}';
        final ok = await confirm(context,
            title: 'Publish now?', message: 'This posts to ${p.platforms.map((x) => x.label).join(', ')} immediately.$warn', action: 'Publish');
        if (!ok) return;
        setState(() => _publishing = apiPlatforms);
        final PublishResult result;
        try {
          result = await api.publish(p.id);
        } finally {
          if (mounted) setState(() => _publishing = null);
        }
        _refresh();
        if (!mounted) return;
        await AppBottomSheet.show<void>(
          context: context,
          title: 'Publish Results',
          icon: Icon(Icons.check_circle_outline_rounded, color: AppTheme.success, size: 22),
          actionsBuilder: (sheetCtx) => [
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(80, 44),
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () => Navigator.pop(sheetCtx),
              child: const Text('Done', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
          builder: (ctx) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (result.message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(result.message, style: TextStyle(fontSize: 13.5, color: AppTheme.textPrimary)),
                ),
              for (final e in result.publishedLinks.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      PlatformBrandIcon(platform: SocialPlatform.parse(e.key), size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${SocialPlatform.parse(e.key).label}: Uploaded',
                          style: TextStyle(color: AppTheme.success, fontWeight: FontWeight.w600),
                        ),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(minimumSize: const Size(44, 38)),
                        onPressed: () => openExternal(ctx, e.value),
                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                        label: const Text('Open'),
                      ),
                    ],
                  ),
                ),
              for (final e in result.errors.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text('${e.key}: ${e.value}', style: TextStyle(color: AppTheme.error, fontSize: 13)),
                ),
            ],
          ),
        );

        // If user also selected assisted-only platforms in a hybrid post, open the sheet after API publishing
        if (assistedPlatforms.isNotEmpty && mounted) {
          await _openCentralizedManualPublishSheet();
        }
      });

  Future<void> _addFootageLink() async {
    final url = await promptText(context, title: 'Add raw footage link', label: 'Drive, Dropbox, WeTransfer… URL', action: 'Add');
    if (url == null || url.isEmpty || !mounted) return;
    if (Uri.tryParse(url)?.hasScheme != true) {
      showError(context, 'Enter a full URL starting with https://');
      return;
    }
    await _run('footage', () async {
      await ref.read(socialApiProvider).submitFootage(p.id, links: [ExternalLink(url: url)]);
      _refresh();
      if (mounted) showInfo(context, 'Footage link added', color: AppTheme.success);
    });
  }

  Future<void> _retry(SocialPlatform platform) => _run('retry', () async {
        await ref.read(socialApiProvider).retryVariant(p.id, platform.id);
        _refresh();
        if (mounted) showInfo(context, 'Retried ${platform.label}');
      });

  @override
  Widget build(BuildContext context) {
    final errors = p.platformErrors;
    final busy = _busy != null;
    final hasMedia = p.finalVideoUrl != null || p.thumbnailUrl != null || p.mediaUrls.isNotEmpty;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
            children: [
              SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        StatusChip(label: p.status.label, color: p.status.color),
                        if (p.isAutoGenerated)
                          StatusChip(
                            label: p.isAutoPosted ? 'Auto-Posted' : 'Auto',
                            color: p.isAutoPosted ? AppTheme.success : AppTheme.primary,
                            icon: Icons.auto_mode_rounded,
                          ),
                        if (p.mediaType != null) StatusChip(label: p.mediaType!, color: AppTheme.textSecondary),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(p.displayTitle, style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 6),
                    Text(
                      [
                        if (p.projectName != null) p.projectName!,
                        if (p.accountName != null) 'from ${p.accountName}',
                        p.scheduledFor == null ? 'Not scheduled' : 'Scheduled ${fmtDateTime(p.scheduledFor)}',
                        if (p.publishedAt != null) 'Published ${fmtDateTime(p.publishedAt)}',
                      ].join(' · '),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    AuditMicroLine(
                      padding: const EdgeInsets.only(top: 6),
                      fontSize: 10,
                      text: buildAuditSummary(
                        createdAt: p.createdAt,
                        updatedAt: p.updatedAt,
                        versionNumber: p.versionNumber,
                      ),
                    ),
                  ],
                ),
              ),
              if (p.scheduledFor != null &&
                  p.scheduledFor!.isAfter(DateTime.now().subtract(const Duration(minutes: 5))) &&
                  p.status == PostStatus.scheduled)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: PublishCountdown(key: ValueKey(p.scheduledFor), scheduledFor: p.scheduledFor!, onDue: _refresh),
                ),
              if (_publishing != null)
                Padding(padding: const EdgeInsets.only(top: 12), child: SectionCard(child: PublishingProgress(platforms: _publishing!)))
              else if (_inFlight)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text('The platform is still processing the video; this page updates by itself.',
                      style: TextStyle(color: AppTheme.textSecondary)),
                ),
              if (errors.isNotEmpty) ...[
                SectionHeader('Publishing errors'),
                SectionCard(
                  borderColor: AppTheme.error.withValues(alpha: 0.5),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    for (final e in errors.entries)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(children: [
                          Expanded(child: Text('${e.key}: ${e.value}', style: TextStyle(color: AppTheme.error))),
                          if (SocialPlatform.parse(e.key) != SocialPlatform.unknown)
                            TextButton(onPressed: busy ? null : () => _retry(SocialPlatform.parse(e.key)), child: const Text('Retry')),
                        ]),
                      ),
                  ]),
                ),
              ],
              if (hasMedia) ...[
                SectionHeader('Media · Tap to Preview'),
                InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => _showPostPreview(context, p),
                  child: SectionCard(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (p.thumbnailUrl != null)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Image.network(p.thumbnailUrl!, cacheWidth: 1080, height: 190, width: double.infinity, fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => const SizedBox.shrink()),
                                const CircleAvatar(
                                  radius: 24,
                                  backgroundColor: Colors.black54,
                                  child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 30),
                                ),
                              ],
                            ),
                          )
                        else
                          Container(
                            height: 110,
                            decoration: BoxDecoration(color: AppTheme.surfaceElevated, borderRadius: BorderRadius.circular(10)),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(p.mediaType == 'video' ? Icons.play_circle_fill_rounded : Icons.photo_library_rounded, color: AppTheme.primary, size: 28),
                                const SizedBox(width: 8),
                                const Text('Tap to open live preview', style: TextStyle(fontWeight: FontWeight.w600)),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              SectionHeader('Caption'),
              SectionCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (p.hook != null && p.hook!.isNotEmpty) ...[
                    Text(p.hook!, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.primary)),
                    const SizedBox(height: 6),
                  ],
                  SelectableText(p.content),
                  if (p.firstComment != null) ...[
                    const SizedBox(height: 6),
                    Text('First comment: ${p.firstComment}', style: Theme.of(context).textTheme.bodyMedium),
                  ],
                ]),
              ),
      if (p.variants.isNotEmpty) ...[
        SectionHeader('Per-platform'),
        for (final v in p.variants)
          Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: SectionCard(
              padding: EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(v.platform.icon, color: v.platform.color, size: 18),
                  SizedBox(width: 8),
                  Expanded(child: Text(v.platform.label, style: TextStyle(fontWeight: FontWeight.w600))),
                  if (v.isSimulated) ...[
                    StatusChip(label: 'SIMULATED', color: AppTheme.warning),
                    SizedBox(width: 6),
                  ],
                  if (v.status != null)
                    StatusChip(
                      label: switch (v.status) {
                        'handed_off' => 'Handed Off',
                        'partially_published' => 'Partial',
                        _ => v.status!.isEmpty ? '' : '${v.status![0].toUpperCase()}${v.status!.substring(1).replaceAll('_', ' ')}',
                      },
                      color: v.status == 'failed'
                          ? AppTheme.error
                          : (v.status == 'published' || v.status == 'delivered')
                              ? AppTheme.success
                              : AppTheme.textSecondary,
                    ),
                ]),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: InkWell(
                    onTap: busy ? null : () => _pickAccountForPlatform(v.platform),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: (v.accountName != null || v.username != null)
                            ? AppTheme.surfaceElevated
                            : AppTheme.warning.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: (v.accountName != null || v.username != null)
                              ? AppTheme.border
                              : AppTheme.warning.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (v.profileImageUrl != null)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: CircleAvatar(
                                radius: 8,
                                backgroundImage: NetworkImage(v.profileImageUrl!),
                              ),
                            )
                          else
                            Icon(
                              (v.accountName != null || v.username != null)
                                  ? Icons.account_circle_rounded
                                  : Icons.swap_horiz_rounded,
                              size: 15,
                              color: (v.accountName != null || v.username != null) ? v.platform.color : AppTheme.warning,
                            ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              v.accountName ?? (v.username != null ? '@${v.username}' : 'Choose account (multiple connected)'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: (v.accountName != null || v.username != null) ? AppTheme.textPrimary : AppTheme.warning,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(Icons.unfold_more_rounded, size: 14, color: AppTheme.textSecondary),
                        ],
                      ),
                    ),
                  ),
                ),
                if (v.customContent?.isNotEmpty ?? false) Padding(padding: EdgeInsets.only(top: 6), child: Text(v.customContent!)),
                if (v.isSimulated)
                  Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('Test mode: nothing was posted to the platform and there is no live link.',
                        style: TextStyle(color: AppTheme.warning, fontSize: 12)),
                  )
                else if (v.errorMessage != null && v.isFailed)
                  Row(children: [
                    Expanded(child: Text(errorText(v.errorMessage!), style: TextStyle(color: AppTheme.error))),
                    TextButton(onPressed: busy ? null : () => _retry(v.platform), child: Text('Retry')),
                  ])
                else if (v.errorMessage != null)
                  Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(errorText(v.errorMessage!), style: TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
                  ),
                if (v.publishedUrl != null && !v.isSimulated)
                  TextButton.icon(
                    onPressed: () => openExternal(context, v.publishedUrl!),
                    icon: Icon(Icons.open_in_new_rounded, size: 16),
                    label: Text('View live post'),
                  ),
              ]),
            ),
          ),
      ],
      if (p.publishedLinks.isNotEmpty) ...[
        SectionHeader('Live links'),
        for (final e in p.publishedLinks.entries.where((e) => !p.variants.any((v) => v.isSimulated && v.platform == SocialPlatform.parse(e.key))))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(SocialPlatform.parse(e.key).icon, color: SocialPlatform.parse(e.key).color),
            title: Text(e.key),
            subtitle: Text(e.value, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => openExternal(context, e.value),
          ),
      ],
      SectionHeader('Raw footage',
          trailing: TextButton.icon(
              onPressed: busy ? null : _addFootageLink, icon: const Icon(Icons.add_link_rounded, size: 16), label: const Text('Add link'))),
      if (p.rawMediaUrls.isEmpty && p.externalStorageLinks.isEmpty)
        SectionCard(child: Text('No footage yet.', style: TextStyle(color: AppTheme.textSecondary)))
      else ...[
        for (final url in p.rawMediaUrls)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.video_file_rounded),
            title: Text(url, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => openExternal(context, url),
          ),
        for (final l in p.externalStorageLinks)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.cloud_rounded),
            title: Text(l.label ?? l.provider ?? 'Link'),
            subtitle: Text(l.url, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => openExternal(context, l.url),
          ),
      ],
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              border: Border(top: BorderSide(color: AppTheme.borderSubtle)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : () => context.pop(),
                    icon: const Icon(Icons.arrow_back_rounded, size: 18),
                    label: const Text('Back'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    onPressed: busy ||
                            (p.variants.isNotEmpty &&
                                p.variants.every((v) => v.status == 'published' || v.status == 'delivered'))
                        ? null
                        : _publish,
                    icon: const Icon(Icons.send_rounded, size: 18),
                    label: Text(
                      p.variants.isNotEmpty &&
                              p.variants.every((v) => v.status == 'published' || v.status == 'delivered')
                          ? 'Published'
                          : 'Publish',
                    ),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
