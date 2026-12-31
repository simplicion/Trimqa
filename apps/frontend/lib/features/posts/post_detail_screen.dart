import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/billing/plan_access_guard.dart';
import '../../core/config/app_config.dart';
import '../../core/providers.dart';
import '../../core/services/active_tasks_service.dart';
import '../../core/services/centralized_manual_publisher.dart';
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
import 'platform_post_preview.dart';
import 'publish_status.dart';
import 'post_providers.dart';

Future<void> openExternal(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    if (context.mounted) showError(context, 'Could not open $url');
  }
}

void _showPostPreview(BuildContext context, SocialPost post, {SocialPlatform? initialPlatform}) {
  final captionsMap = <SocialPlatform, String>{};
  final titlesMap = <SocialPlatform, String>{};
  final formatsMap = <SocialPlatform, String>{};
  final handlesMap = <SocialPlatform, String>{};
  for (final v in post.variants) {
    if (v.customContent != null && v.customContent!.trim().isNotEmpty) {
      captionsMap[v.platform] = SocialPost.sanitizeCaptionDisplay(v.customContent!);
    }
    if (v.platformMeta['title'] != null) titlesMap[v.platform] = v.platformMeta['title'].toString();
    final fmt = v.platformMeta['format']?.toString() ?? (v.platformMeta['isShort'] == true ? 'short' : null);
    if (fmt != null) formatsMap[v.platform] = fmt;
    final h = v.username ?? v.accountName;
    if (h != null && h.isNotEmpty) handlesMap[v.platform] = h;
  }

  final previewUrls = post.mediaUrls.isNotEmpty
      ? post.mediaUrls
      : [
          if (post.finalVideoUrl != null) post.finalVideoUrl! else if (post.thumbnailUrl != null) post.thumbnailUrl!,
        ];
  final enabled = post.platforms.isNotEmpty ? post.platforms : null;
  final selected = (initialPlatform != null && (enabled == null || enabled.contains(initialPlatform)))
      ? initialPlatform
      : (post.platforms.firstOrNull ?? SocialPlatform.instagram);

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
              caption: SocialPost.sanitizeCaptionDisplay(post.content),
              title: post.title,
              hook: post.hook,
              mediaUrls: previewUrls,
              thumbnailUrl: post.thumbnailUrl,
              mediaType: post.mediaType,
              selectedPlatform: selected,
              enabledPlatforms: enabled,
              showPlatformSwitcher: true,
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
        actions: [
          if (post.hasValue) ...[
            IconButton(
              tooltip: 'Share',
              icon: const Icon(Icons.share_rounded),
              onPressed: () {
                final p = post.value!;
                ShareLinkHelper.shareTarget(
                  context: context,
                  ref: ref,
                  targetType: 'post_preview',
                  targetId: p.id,
                  title: p.displayTitle,
                  subtitle: SocialPost.sanitizeCaptionDisplay(p.content),
                  previewImageUrl: p.thumbnailUrl ?? p.mediaUrls.firstOrNull,
                  mediaUrl: p.finalVideoUrl,
                );
              },
            ),
            IconButton(
              tooltip: 'Edit',
              icon: const Icon(Icons.edit_rounded),
              onPressed: () => context.push('/posts/$postId/edit'),
            ),
            if (post.value!.status != PostStatus.publishing)
              IconButton(
                tooltip: 'Delete post',
                icon: const Icon(Icons.delete_outline_rounded),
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
  PublishProgressSnapshot? _publishProgress;
  Timer? _poll;
  Timer? _progressTimer;
  int _polls = 0;
  bool _expandCaption = false;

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
    _progressTimer?.cancel();
    super.dispose();
  }

  Future<void> _handoffPlatformDirectly(SocialPlatform platform) async {
    final variant = p.variants.where((v) => v.platform == platform).firstOrNull;
    final rawCaption = SocialPost.sanitizeCaptionDisplay(
      variant?.customContent?.trim().isNotEmpty == true ? variant!.customContent! : p.content,
    );
    final rawTitle = variant?.platformMeta['title']?.toString() ?? p.title;
    final mediaUrls = p.mediaUrls.isNotEmpty
        ? p.mediaUrls
        : [if (p.finalVideoUrl != null) p.finalVideoUrl!];

    final localPaths = <String>[];
    Directory? tempDir;
    try {
      if (!kIsWeb && mediaUrls.isNotEmpty) {
        tempDir = await Directory.systemTemp.createTemp('trimqa_handoff_');
        final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 20), receiveTimeout: const Duration(seconds: 60)));
        for (var i = 0; i < mediaUrls.length; i++) {
          final raw = mediaUrls[i].trim();
          if (raw.isEmpty) continue;
          if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
            if (File(raw).existsSync()) localPaths.add(raw);
            continue;
          }
          final isVid = raw.toLowerCase().contains('.mp4') || p.mediaType == 'video';
          final ext = isVid ? 'mp4' : 'jpg';
          final dest = '${tempDir.path}/slide_${i + 1}.$ext';
          try {
            await dio.download(raw, dest);
            if (File(dest).existsSync() && File(dest).lengthSync() > 256) {
              localPaths.add(dest);
            }
          } catch (_) {}
        }
      }

      if (!mounted) return;
      final isVid = p.mediaType == 'video' || mediaUrls.any((u) => u.toLowerCase().contains('.mp4'));
      final payload = UniversalPlatformPayload(
        platform: platform,
        caption: rawCaption,
        title: rawTitle,
        mediaPath: localPaths.firstOrNull,
        mediaPaths: localPaths,
        mimeType: isVid ? 'video/*' : (localPaths.length > 1 ? 'image/*' : 'image/jpeg'),
        sourceContentId: p.id,
        projectId: p.projectId,
      );
      final res = await CentralizedManualPublisher.publish(context: context, payload: payload);
      if (mounted) {
        if (res.success) {
          await ref.read(socialApiProvider).updateAssistedPublishStatus(
                p.id,
                platform: platform.id,
                status: 'handed_off',
                platformMeta: const {},
              ).catchError((_) => <String, dynamic>{});
          _refresh();
          if (mounted) showInfo(context, res.message, color: AppTheme.success);
        } else {
          showError(context, res.message);
        }
      }
    } finally {
      if (tempDir != null) {
        Future.delayed(const Duration(minutes: 2), () {
          tempDir?.delete(recursive: true).catchError((_) => tempDir!);
        });
      }
    }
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
      await action();
    } catch (e) {
      if (mounted) {
        final handled = await handlePlanLockError(context, ref, e);
        if (!handled && mounted) showError(context, e);
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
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

  Future<void> _publish() async {
    final allowed = await guardPlanFeature(
      context,
      ref,
      featureKey: 'auto_post',
      title: 'Direct Auto-Posting Locked',
      message:
          'Starter includes Manual Download & Share. Upgrade to Creator (₹1,000/mo) or Pro (₹1,500/mo) for Direct Auto-Posting & Scheduling.',
    );
    if (!allowed || !mounted) return;
    await _run('publish', () async {
        final unpublishedVariants = p.variants
            .where((v) => v.status != 'published' && v.status != 'delivered')
            .toList();
        final unpublishedPlatforms = unpublishedVariants.map((v) => v.platform).toList();
        if (p.variants.isNotEmpty && unpublishedPlatforms.isEmpty) {
          showInfo(context, 'Already published on all selected platforms. Edit post to add another platform.', color: AppTheme.warning);
          return;
        }
        final api = ref.read(socialApiProvider);
        final targetPlatforms = unpublishedPlatforms.isEmpty ? p.platforms : unpublishedPlatforms;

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

        final isNonVideo = p.mediaType != 'video' &&
            p.finalVideoUrl == null &&
            !p.mediaUrls.any((u) => u.toLowerCase().contains('.mp4'));
        final hasYouTubeCommunityTarget =
            targetPlatforms.contains(SocialPlatform.youtube) && isNonVideo && p.mediaUrls.isNotEmpty;
        String ytCarouselMode = 'community';

        final confirmed = await AppBottomSheet.show<bool>(
          context: context,
          title: 'Publish now?',
          icon: Icon(Icons.rocket_launch_rounded, color: AppTheme.primary, size: 22),
          actionsBuilder: (sheetCtx) => [
            OutlinedButton(
              onPressed: () => Navigator.pop(sheetCtx, false),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: AppTheme.border),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(sheetCtx, true),
              style: TextButton.styleFrom(
                minimumSize: const Size(110, 44),
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('Publish', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            ),
          ],
          builder: (_) => StatefulBuilder(
            builder: (_, setModalState) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Publishing to ${targetPlatforms.map((x) => x.label).join(', ')}',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final pl in targetPlatforms)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PlatformBrandIcon(platform: pl, size: 15),
                            const SizedBox(width: 6),
                            Text(
                              pl == SocialPlatform.youtube && isNonVideo
                                  ? (ytCarouselMode == 'short' ? 'YouTube · Auto Short' : 'YouTube · Community')
                                  : pl.label,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                if (hasYouTubeCommunityTarget) ...[
                  const SizedBox(height: 12),
                  Text('YouTube Carousel Mode', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Text('Community Slides', style: TextStyle(fontSize: 11.5)),
                          selected: ytCarouselMode == 'community',
                          onSelected: (_) => setModalState(() => ytCarouselMode = 'community'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: const Text('Auto Short (MP4)', style: TextStyle(fontSize: 11.5)),
                          selected: ytCarouselMode == 'short',
                          onSelected: (_) => setModalState(() => ytCarouselMode = 'short'),
                        ),
                      ),
                    ],
                  ),
                ],
                if (readiness.warnings.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.warning.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.warning.withValues(alpha: 0.35)),
                    ),
                    child: Text(
                      readiness.warnings.join('\n• '),
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.4),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
        if (confirmed != true || !mounted) return;

        final taskId = 'publish:${p.id}';
        final tasksNotifier = ref.read(activeTasksProvider.notifier);
        tasksNotifier.upsert(
          ActiveTaskItem(
            id: taskId,
            kind: 'post_publish',
            projectId: p.projectId,
            title: 'Publishing ${p.displayTitle}',
            stage: 'Starting upload…',
            progress: 2,
            status: ActiveTaskStatus.running,
            updatedAt: DateTime.now(),
            route: '/posts/${p.id}',
          ),
          notify: false,
        );

        setState(() {
          _publishing = targetPlatforms;
          _publishProgress = PublishProgressSnapshot(
            postId: p.id,
            overallPercent: 2,
            stage: 'Preparing media & accounts…',
            active: true,
          );
        });

        _progressTimer?.cancel();
        _progressTimer = Timer.periodic(const Duration(milliseconds: 650), (_) async {
          final snap = await api.getPublishProgress(p.id);
          if (!mounted || snap == null) return;
          setState(() => _publishProgress = snap);
          tasksNotifier.upsert(
            ActiveTaskItem(
              id: taskId,
              kind: 'post_publish',
              projectId: p.projectId,
              title: 'Publishing ${p.displayTitle}',
              stage: snap.stage.isNotEmpty ? snap.stage : 'Uploading…',
              progress: snap.overallPercent.clamp(1, 99),
              status: ActiveTaskStatus.running,
              updatedAt: DateTime.now(),
              route: '/posts/${p.id}',
            ),
            notify: false,
          );
        });

        final PublishResult result;
        try {
          result = await api.publish(p.id, youtubeCarouselMode: hasYouTubeCommunityTarget ? ytCarouselMode : null);
          tasksNotifier.complete(
            taskId,
            stage: result.message.isNotEmpty ? result.message : 'Published successfully',
            route: '/posts/${p.id}',
          );
        } catch (e) {
          tasksNotifier.fail(taskId, errorText(e));
          rethrow;
        } finally {
          _progressTimer?.cancel();
          _progressTimer = null;
          if (mounted) {
            setState(() {
              _publishing = null;
              _publishProgress = null;
            });
          }
        }

        _refresh();
        if (!mounted) return;
        final assistedReady = result.readyToPublishPlatforms.map(SocialPlatform.parse).where((x) => x != SocialPlatform.unknown).toList();
        if (assistedReady.length == 1 && result.publishedLinks.isEmpty && result.errors.isEmpty) {
          await _handoffPlatformDirectly(assistedReady.first);
          return;
        }

        await AppBottomSheet.show<void>(
          context: context,
          title: 'Publish Results',
          icon: Icon(
            result.errors.isEmpty ? Icons.check_circle_outline_rounded : Icons.info_outline_rounded,
            color: result.errors.isEmpty ? AppTheme.success : AppTheme.warning,
            size: 22,
          ),
          actionsBuilder: (sheetCtx) => [
            for (final pl in assistedReady)
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: pl.color,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () {
                  Navigator.pop(sheetCtx);
                  _handoffPlatformDirectly(pl);
                },
                icon: Icon(pl.icon, size: 16),
                label: Text('Open ${pl.label}'),
              ),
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
              for (final pl in assistedReady)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    pl == SocialPlatform.youtube
                        ? 'YouTube Community: Slides & caption are ready — tap "Open YouTube" below to post to Community.'
                        : '${pl.label}: Ready for quick native handoff — tap "Open ${pl.label}" below.',
                    style: TextStyle(color: AppTheme.textSecondary, fontSize: 12.5),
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
      });
  }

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

  Future<void> _retry(SocialPlatform platform) async {
    final allowed = await guardPlanFeature(
      context,
      ref,
      featureKey: 'auto_post',
      title: 'Direct Auto-Posting Locked',
      message:
          'Starter includes Manual Download & Share. Upgrade to Creator (₹1,000/mo) or Pro (₹1,500/mo) for Direct Auto-Posting.',
    );
    if (!allowed || !mounted) return;
    await _run('retry', () async {
      await ref.read(socialApiProvider).retryVariant(p.id, platform.id);
      _refresh();
      if (mounted) showInfo(context, 'Retried ${platform.label}');
    });
  }

  @override
  Widget build(BuildContext context) {
    final errors = p.platformErrors;
    final busy = _busy != null;
    final mediaList = p.mediaUrls.isNotEmpty
        ? p.mediaUrls
        : [if (p.finalVideoUrl != null) p.finalVideoUrl! else if (p.thumbnailUrl != null) p.thumbnailUrl!];
    final hasMedia = mediaList.isNotEmpty || p.finalVideoUrl != null || p.thumbnailUrl != null;
    final cleanCaption = SocialPost.sanitizeCaptionDisplay(p.content).trim();
    final isLongCaption = cleanCaption.length > 180 || '\n'.allMatches(cleanCaption).length >= 4;
    final isScheduledSoon = p.scheduledFor != null &&
        p.scheduledFor!.isAfter(DateTime.now().subtract(const Duration(minutes: 5))) &&
        p.status == PostStatus.scheduled;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 20),
            children: [
              SectionCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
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
                        ),
                        if (p.platforms.isNotEmpty)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final pl in p.platforms)
                                Padding(
                                  padding: const EdgeInsets.only(left: 4),
                                  child: InkWell(
                                    onTap: () => _showPostPreview(context, p, initialPlatform: pl),
                                    borderRadius: BorderRadius.circular(12),
                                    child: PlatformBrandIcon(platform: pl, size: 18),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      p.displayTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, height: 1.25),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (p.projectName != null) p.projectName!,
                        if (p.accountName != null) p.accountName!,
                        p.scheduledFor == null ? 'Not scheduled' : 'Scheduled ${fmtDateTime(p.scheduledFor)}',
                        if (p.publishedAt != null) 'Published ${fmtDateTime(p.publishedAt)}',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                    if (isScheduledSoon) ...[
                      const SizedBox(height: 8),
                      PublishCountdown(key: ValueKey(p.scheduledFor), scheduledFor: p.scheduledFor!, onDue: _refresh),
                    ],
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
              if (_publishing != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: SectionCard(
                    padding: const EdgeInsets.all(12),
                    child: PublishingProgress(
                      platforms: _publishing!,
                      overallPercent: _publishProgress?.overallPercent,
                      stage: _publishProgress?.stage,
                      variantProgress: {
                        for (final e in (_publishProgress?.variants ?? const {}).entries)
                          e.key: (percent: e.value.percent, stage: e.value.stage, status: e.value.status),
                      },
                    ),
                  ),
                )
              else if (_inFlight)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text('The platform is still processing the media; this page updates by itself.',
                      style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary)),
                ),
              if (errors.isNotEmpty) ...[
                SectionHeader('Publishing errors'),
                SectionCard(
                  borderColor: AppTheme.error.withValues(alpha: 0.5),
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    for (final e in errors.entries)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(children: [
                          Expanded(child: Text('${e.key}: ${e.value}', style: TextStyle(color: AppTheme.error, fontSize: 12.5))),
                          if (SocialPlatform.parse(e.key) != SocialPlatform.unknown)
                            TextButton(onPressed: busy ? null : () => _retry(SocialPlatform.parse(e.key)), child: const Text('Retry')),
                        ]),
                      ),
                  ]),
                ),
              ],
              if (hasMedia) ...[
                SectionHeader(
                  'Media',
                  trailing: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => _showPostPreview(context, p),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.devices_rounded, size: 14, color: AppTheme.primary),
                          const SizedBox(width: 4),
                          Text('All Platforms', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.primary)),
                        ],
                      ),
                    ),
                  ),
                ),
                _InlinePostMediaBox(
                  mediaUrls: mediaList,
                  thumbnailUrl: p.thumbnailUrl,
                  mediaType: p.mediaType,
                  onTapPreview: () => _showPostPreview(context, p),
                ),
              ],
              SectionHeader('Caption'),
              SectionCard(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (p.hook != null && p.hook!.isNotEmpty) ...[
                    Text(p.hook!, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.primary)),
                    const SizedBox(height: 5),
                  ],
                  SelectableText(
                    cleanCaption,
                    maxLines: (_expandCaption || !isLongCaption) ? null : 4,
                    style: const TextStyle(fontSize: 13, height: 1.4),
                  ),
                  if (isLongCaption)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 28),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => setState(() => _expandCaption = !_expandCaption),
                        child: Text(_expandCaption ? 'Show less' : 'Show more', style: const TextStyle(fontSize: 12)),
                      ),
                    ),
                  if (p.firstComment != null) ...[
                    const SizedBox(height: 6),
                    Text('First comment: ${p.firstComment}', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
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
                if (v.platform == SocialPlatform.youtube) ...[
                  () {
                    final ytTitle = (v.platformMeta['title']?.toString() ?? '').trim();
                    if (ytTitle.isEmpty || ytTitle == p.displayTitle) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Title: $ytTitle',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                      ),
                    );
                  }(),
                ],
                () {
                  final customText = SocialPost.sanitizeCaptionDisplay(v.customContent ?? '').trim();
                  if (customText.isEmpty || customText == cleanCaption) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(customText),
                  );
                }(),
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
                  child: () {
                    final allDone = p.variants.isNotEmpty &&
                        p.variants.every((v) => v.status == 'published' || v.status == 'delivered');
                    final hasSomeDoneAndFailures = !allDone &&
                        p.variants.any((v) => v.status == 'published' || v.status == 'delivered') &&
                        p.variants.any((v) => v.isFailed);
                    return FilledButton.icon(
                      onPressed: busy || allDone ? null : _publish,
                      icon: Icon(
                        hasSomeDoneAndFailures ? Icons.refresh_rounded : Icons.send_rounded,
                        size: 18,
                      ),
                      label: Text(
                        allDone
                            ? 'Published'
                            : (hasSomeDoneAndFailures ? 'Retry Failed' : 'Publish'),
                      ),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                    );
                  }(),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _InlinePostMediaBox extends StatefulWidget {
  const _InlinePostMediaBox({
    required this.mediaUrls,
    required this.onTapPreview,
    this.thumbnailUrl,
    this.mediaType,
  });

  final List<String> mediaUrls;
  final String? thumbnailUrl;
  final String? mediaType;
  final VoidCallback onTapPreview;

  @override
  State<_InlinePostMediaBox> createState() => _InlinePostMediaBoxState();
}

class _InlinePostMediaBoxState extends State<_InlinePostMediaBox> {
  final PageController _pageController = PageController();
  int _index = 0;

  static bool _isVideo(String u) {
    final l = Uri.tryParse(u)?.path.toLowerCase() ?? u.toLowerCase();
    return l.endsWith('.mp4') || l.endsWith('.mov') || l.endsWith('.webm') || l.endsWith('.m4v') || l.contains('/video/');
  }

  static String _resolveUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return trimmed;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) return trimmed;
    if (trimmed.startsWith('/uploads/') || trimmed.startsWith('uploads/')) {
      final path = trimmed.startsWith('/') ? trimmed : '/$trimmed';
      return '${AppConfig.apiBaseUrl}$path';
    }
    return trimmed;
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Widget _buildSingleSlide(String url) {
    final resolved = _resolveUrl(url);
    final isVid = _isVideo(resolved) || (widget.mediaType == 'video' && widget.mediaUrls.length <= 1);
    if (isVid) {
      return CompactMediaViewport(
        mediaUrl: resolved,
        thumbnailUrl: widget.thumbnailUrl != null ? _resolveUrl(widget.thumbnailUrl!) : null,
        fit: BoxFit.cover,
      );
    }
    final isRemote = resolved.startsWith('http://') || resolved.startsWith('https://');
    if (!kIsWeb && !isRemote && File(resolved).existsSync()) {
      return Image.file(File(resolved), fit: BoxFit.contain);
    }
    return Image.network(
      resolved,
      fit: BoxFit.contain,
      loadingBuilder: (_, child, progress) {
        if (progress == null) return child;
        return const Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)));
      },
      errorBuilder: (_, _, _) => const Center(child: Icon(Icons.broken_image_rounded, color: Colors.white38, size: 32)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final urls = widget.mediaUrls;
    final total = urls.length;
    final isCarousel = total > 1;

    return SectionCard(
      padding: const EdgeInsets.all(8),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Container(
              height: isCarousel ? 280 : 220,
              color: const Color(0xFF0E0E11),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    onTap: widget.onTapPreview,
                    child: urls.isEmpty
                        ? const Center(child: Icon(Icons.photo_library_rounded, color: Colors.white54, size: 32))
                        : PageView.builder(
                            controller: _pageController,
                            itemCount: urls.length,
                            onPageChanged: (i) => setState(() => _index = i),
                            itemBuilder: (_, i) => _buildSingleSlide(urls[i]),
                          ),
                  ),
                  if (isCarousel) ...[
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.72), borderRadius: BorderRadius.circular(12)),
                        child: Text(
                          '${_index + 1} / $total',
                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    if (_index > 0)
                      Positioned(
                        left: 6,
                        top: 0,
                        bottom: 0,
                        child: Center(
                          child: InkWell(
                            onTap: () => _pageController.previousPage(duration: const Duration(milliseconds: 220), curve: Curves.easeOut),
                            child: CircleAvatar(
                              radius: 14,
                              backgroundColor: Colors.black.withValues(alpha: 0.55),
                              child: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 20),
                            ),
                          ),
                        ),
                      ),
                    if (_index < total - 1)
                      Positioned(
                        right: 6,
                        top: 0,
                        bottom: 0,
                        child: Center(
                          child: InkWell(
                            onTap: () => _pageController.nextPage(duration: const Duration(milliseconds: 220), curve: Curves.easeOut),
                            child: CircleAvatar(
                              radius: 14,
                              backgroundColor: Colors.black.withValues(alpha: 0.55),
                              child: const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 20),
                            ),
                          ),
                        ),
                      ),
                  ],
                  Positioned(
                    bottom: 8,
                    right: 8,
                    child: InkWell(
                      onTap: widget.onTapPreview,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(10)),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.open_in_full_rounded, color: Colors.white, size: 12),
                            SizedBox(width: 4),
                            Text('Preview', style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isCarousel) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (int i = 0; i < total; i++)
                  Container(
                    width: i == _index ? 16 : 6,
                    height: 6,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(3),
                      color: i == _index ? AppTheme.primary : AppTheme.textMuted.withValues(alpha: 0.35),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
