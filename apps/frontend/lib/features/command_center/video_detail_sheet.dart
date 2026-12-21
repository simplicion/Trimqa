import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/ai/ai_inference_router.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/json.dart';
import '../../core/widgets/ai_brand_icon.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/platform_brand_icon.dart';
import '../../core/widgets/universal_skeleton.dart';
import '../../data/models/engagement_rule.dart';
import '../../data/models/platform.dart';
import '../posts/platform_post_preview.dart';
import 'cc_widgets.dart';

final videoCommentsProvider = FutureProvider.autoDispose.family<
    Json,
    ({
      String platform,
      String projectId,
      String mediaId,
      String? socialAccountId,
      String? postId,
    })>(
  (ref, k) => ref.watch(socialApiProvider).videoComments(
        k.platform,
        k.projectId,
        k.mediaId,
        socialAccountId: k.socialAccountId,
        postId: k.postId,
      ),
);

/// Opens the 50/50 Video Detail Bottom Sheet for any Reel, Video, or Static Post.
Future<void> showVideoDetailSheet(
  BuildContext context, {
  required String platform,
  required String projectId,
  required Json video,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => VideoDetailSheet(
      platform: platform,
      projectId: projectId,
      video: video,
    ),
  );
}

class VideoDetailSheet extends ConsumerStatefulWidget {
  const VideoDetailSheet({
    super.key,
    required this.platform,
    required this.projectId,
    required this.video,
  });

  final String platform;
  final String projectId;
  final Json video;

  @override
  ConsumerState<VideoDetailSheet> createState() => _VideoDetailSheetState();
}

class _VideoDetailSheetState extends ConsumerState<VideoDetailSheet> {
  String _bucketFilter = 'ALL';
  String? _replyingCommentId;
  final _replyCtl = TextEditingController();
  bool _sendingReply = false;
  bool _draftingAi = false;
  final Set<String> _likingIds = {};
  final Set<String> _likedIds = {};

  bool _automationEnabled = false;
  String? _attachedRuleId;
  List<EngagementRule> _rules = const [];
  bool _loadingRules = true;
  bool _savingRule = false;

  String get _mediaId => jStrOr(widget.video['id'], '');
  String? get _postId => jStr(widget.video['postId']);
  String? get _socialAccountId => jStr(widget.video['socialAccountId']);
  SocialPlatform get _socialPlatform => SocialPlatform.parse(widget.platform);

  @override
  void initState() {
    super.initState();
    _attachedRuleId = jStr(widget.video['attachedRuleId']);
    _automationEnabled = _attachedRuleId != null && _attachedRuleId!.isNotEmpty;
    _loadRules();
  }

  @override
  void dispose() {
    _replyCtl.dispose();
    super.dispose();
  }

  Future<void> _loadRules() async {
    try {
      final rules = await ref.read(socialApiProvider).listEngagementRules(projectId: widget.projectId);
      if (!mounted) return;
      final existing = rules.where((r) =>
          (r.platformMediaId != null && r.platformMediaId == _mediaId) ||
          (_postId != null && r.postId == _postId)).firstOrNull;
      setState(() {
        _rules = rules;
        if (existing != null) {
          _attachedRuleId = existing.id;
          _automationEnabled = existing.status == 'active';
        }
        _loadingRules = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingRules = false);
    }
  }

  Future<void> _bindRule(String ruleId, bool active) async {
    setState(() => _savingRule = true);
    try {
      final payload = <String, dynamic>{
        'status': active ? 'active' : 'paused',
        if (active && _postId != null && _postId!.isNotEmpty) ...{
          'postId': _postId,
          'platformMediaId': null,
        } else if (active && _mediaId.isNotEmpty) ...{
          'platformMediaId': _mediaId,
          'postId': null,
        },
      };
      await ref.read(socialApiProvider).updateEngagementRule(ruleId, payload);
      if (!mounted) return;
      setState(() {
        _attachedRuleId = ruleId;
        _automationEnabled = active;
        _savingRule = false;
      });
      showSuccess(context, active ? 'Automation enabled for this video.' : 'Automation paused.');
    } catch (e) {
      if (mounted) {
        setState(() => _savingRule = false);
        showError(context, errorText(e));
      }
    }
  }

  Future<void> _openProfile(String? url) async {
    if (url == null || url.isEmpty) {
      showInfo(context, 'Profile URL unavailable.');
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (mounted) showError(context, 'Could not open profile.');
    }
  }

  Future<void> _likeComment(String commentId) async {
    if (_likingIds.contains(commentId)) return;
    setState(() => _likingIds.add(commentId));
    try {
      await ref.read(socialApiProvider).likePlatformComment(
            widget.platform,
            widget.projectId,
            commentId,
            socialAccountId: _socialAccountId,
          );
      if (mounted) {
        setState(() {
          _likingIds.remove(commentId);
          _likedIds.add(commentId);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _likingIds.remove(commentId));
        showError(context, errorText(e));
      }
    }
  }

  Future<void> _draftAiReply(Json comment) async {
    setState(() => _draftingAi = true);
    try {
      final author = jStrOr(comment['authorName'], 'user');
      final text = jStrOr(comment['text'], '');
      final videoTitle = jStrOr(widget.video['title'], '');
      await ref.read(aiSettingsRepositoryProvider).ensureLoaded();
      await ref.read(localModelManagerProvider).ensureReady();
      final router = ref.read(aiInferenceRouterProvider);
      if (router.shouldUseDirectLocalOrByok) {
        final routed = await router.complete(
          systemPrompt:
              'Write 1 warm, concise ${platformLabel(widget.platform)} public comment reply (no emojis, max 2 sentences) '
              'under the video "$videoTitle". Reply directly to @$author.',
          userPrompt: text,
          temperature: 0.6,
          maxOutputTokens: 160,
        );
        if (mounted) {
          setState(() {
            _replyCtl.text = AiInferenceRouter.decodeJsonObjectOrNull(routed.text)?['reply']?.toString() ?? routed.text.trim();
            _draftingAi = false;
          });
        }
        return;
      }
      final res = await ref.read(socialApiProvider).platformAi(
        widget.platform,
        'humanize',
        {'text': 'Thanks @$author for sharing that on "$videoTitle". Appreciate you watching.'},
      );
      if (mounted) {
        setState(() {
          _replyCtl.text = jStrOr(res['text'], 'Thanks @$author!');
          _draftingAi = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _draftingAi = false);
        showError(context, errorText(e));
      }
    }
  }

  Future<void> _sendReply(String commentId) async {
    final text = _replyCtl.text.trim();
    if (text.isEmpty || _sendingReply) return;
    setState(() => _sendingReply = true);
    try {
      await ref.read(socialApiProvider).replyToPlatformComment(
            widget.platform,
            widget.projectId,
            commentId,
            text: text,
            socialAccountId: _socialAccountId,
          );
      if (!mounted) return;
      _replyCtl.clear();
      setState(() {
        _sendingReply = false;
        _replyingCommentId = null;
      });
      ref.invalidate(videoCommentsProvider((
        platform: widget.platform,
        projectId: widget.projectId,
        mediaId: _mediaId,
        socialAccountId: _socialAccountId,
        postId: _postId,
      )));
      showSuccess(context, 'Reply posted to ${platformLabel(widget.platform)}.');
    } catch (e) {
      if (mounted) {
        setState(() => _sendingReply = false);
        showError(context, errorText(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = (
      platform: widget.platform,
      projectId: widget.projectId,
      mediaId: _mediaId,
      socialAccountId: _socialAccountId,
      postId: _postId,
    );
    final commentsAsync = ref.watch(videoCommentsProvider(key));
    final title = jStrOr(widget.video['title'], 'Post');
    final thumb = jStr(widget.video['thumbnailUrl']);
    final videoUrl = jStr(widget.video['videoUrl']);
    final views = jInt(widget.video['views']) ?? 0;
    final likes = jInt(widget.video['likes']) ?? 0;
    final commentsCount = jInt(widget.video['commentsCount']) ?? 0;
    final baseInquiries = jInt(widget.video['inquiries']) ?? 0;
    final baseConversions = jInt(widget.video['conversions']) ?? 0;
    final baseUnread = jInt(widget.video['unread']) ?? 0;
    final permalink = jStr(widget.video['permalink']);

    return DraggableScrollableSheet(
      initialChildSize: 0.88,
      minChildSize: 0.55,
      maxChildSize: 0.96,
      expand: false,
      builder: (ctx, scrollCtl) => Container(
        decoration: AppDecorations.sheet(),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.sm, AppSpacing.xs),
              child: Column(
                children: [
                  const AppSheetGrabHandle(),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      PlatformBrandIcon(platform: _socialPlatform, size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.sheetTitle(AppTheme.textPrimary),
                        ),
                      ),
                      if (permalink != null && permalink.isNotEmpty)
                        IconButton(
                          tooltip: 'Open on ${platformLabel(widget.platform)}',
                          icon: Icon(Icons.open_in_new_rounded, size: 19, color: AppTheme.textSecondary),
                          onPressed: () => _openProfile(permalink),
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
            Divider(color: AppTheme.border, height: 1),
            Expanded(
              child: ListView(
                controller: scrollCtl,
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.sm,
                  AppSpacing.md,
                  MediaQuery.of(context).viewInsets.bottom + AppSpacing.xxl,
                ),
                children: [
                  // ── Spacious Hero Row (Thumbnail + Title/Caption) ──
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 96,
                          height: 120,
                          color: Colors.black87,
                          child: CompactMediaViewport(
                            mediaUrl: (videoUrl != null && videoUrl.isNotEmpty && !videoUrl.contains('youtube.com/watch'))
                                ? videoUrl
                                : null,
                            thumbnailUrl: thumb,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                StatusChip(
                                  label: jStrOr(widget.video['mediaType'], 'POST'),
                                  color: AppTheme.primary,
                                ),
                                const Spacer(),
                                if (jDate(widget.video['publishedAt']) case final dt?)
                                  Text(
                                    timeAgo(dt),
                                    style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, height: 1.25),
                            ),
                            if (jStrOr(widget.video['caption'], '').isNotEmpty &&
                                jStrOr(widget.video['caption'], '') != title) ...[
                              const SizedBox(height: 4),
                              Text(
                                jStrOr(widget.video['caption'], ''),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.3),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // ── Full-Width 3x2 Analytics Grid (Zero Truncation) ──
                  commentsAsync.when(
                    loading: () => _buildAnalyticsGrid(
                      views: views,
                      likes: likes,
                      commentsCount: commentsCount,
                      inquiries: baseInquiries,
                      conversions: baseConversions,
                      unread: baseUnread,
                    ),
                    error: (_, _) => _buildAnalyticsGrid(
                      views: views,
                      likes: likes,
                      commentsCount: commentsCount,
                      inquiries: baseInquiries,
                      conversions: baseConversions,
                      unread: baseUnread,
                    ),
                    data: (d) => _buildAnalyticsGrid(
                      views: views,
                      likes: likes,
                      commentsCount: commentsCount > 0
                          ? commentsCount
                          : jList(d['comments'], (m) => m).length,
                      inquiries: jInt(d['inquiriesCount']) ?? baseInquiries,
                      conversions: jInt(d['conversionsCount']) ?? baseConversions,
                      unread: jInt(d['unreadCount']) ?? baseUnread,
                    ),
                  ),
                  const SizedBox(height: 14),

                  // ── Video Scoped Automation Toggle & Picker ──
                  SectionCard(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Video Automation',
                                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: AppTheme.textPrimary),
                              ),
                            ),
                            if (_savingRule)
                              const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            else
                              Switch(
                                value: _automationEnabled,
                                onChanged: (v) async {
                                  if (_attachedRuleId != null && _attachedRuleId!.isNotEmpty) {
                                    await _bindRule(_attachedRuleId!, v);
                                  } else if (v && _rules.isNotEmpty) {
                                    await _bindRule(_rules.first.id, true);
                                  } else {
                                    setState(() => _automationEnabled = v);
                                  }
                                },
                              ),
                          ],
                        ),
                        if (_automationEnabled) ...[
                          const Divider(height: 14),
                          if (_loadingRules)
                            const LinearProgressIndicator()
                          else if (_rules.isEmpty)
                            TextButton.icon(
                              onPressed: () {
                                Navigator.of(context).pop();
                                context.push('/projects/${widget.projectId}/engagement');
                              },
                              icon: const Icon(Icons.add_rounded, size: 16),
                              label: const Text('Create Automation Rule'),
                            )
                          else
                            DropdownButtonFormField<String>(
                              initialValue: _rules.any((r) => r.id == _attachedRuleId) ? _attachedRuleId : _rules.first.id,
                              decoration: fieldDecoration('Active Rule'),
                              items: [
                                for (final r in _rules)
                                  DropdownMenuItem(value: r.id, child: Text(r.name, overflow: TextOverflow.ellipsis)),
                              ],
                              onChanged: (val) {
                                if (val != null) _bindRule(val, true);
                              },
                            ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // ── Comments Triage & Direct Actions ──
                  const SectionHeader('Comments & Inquiries'),
                  commentsAsync.when(
                    loading: () => const UniversalSkeleton(type: SkeletonType.activity, itemCount: 3),
                    error: (e, _) => ErrorView(
                      error: e,
                      compact: true,
                      onRetry: () => ref.invalidate(videoCommentsProvider(key)),
                    ),
                    data: (data) {
                      final comments = jList(data['comments'], (m) => m);
                      final buckets = jMap(data['bucketCounts']);
                      final filtered = _bucketFilter == 'ALL'
                          ? comments
                          : comments.where((c) => jStrOr(c['bucket'], 'GENERAL') == _bucketFilter).toList();

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final b in [
                                  ('ALL', 'All (${comments.length})'),
                                  ('LEAD', 'Leads (${jInt(buckets['LEAD']) ?? 0})'),
                                  ('QUESTION', 'Questions (${jInt(buckets['QUESTION']) ?? 0})'),
                                  ('KEYWORD', 'Keyword (${jInt(buckets['KEYWORD']) ?? 0})'),
                                  ('SUPPORT', 'Support (${jInt(buckets['SUPPORT']) ?? 0})'),
                                ])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      label: Text(b.$2, style: const TextStyle(fontSize: 11.5)),
                                      selected: _bucketFilter == b.$1,
                                      onSelected: (_) => setState(() => _bucketFilter = b.$1),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          if (filtered.isEmpty)
                            SectionCard(
                              child: Text(
                                'No comments match this filter yet.',
                                style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                              ),
                            )
                          else
                            for (final cm in filtered)
                              _buildCommentCard(cm),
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

  Widget _buildAnalyticsGrid({
    required int views,
    required int likes,
    required int commentsCount,
    required int inquiries,
    required int conversions,
    required int unread,
  }) {
    Widget statBox(String label, String value, Color color) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: AppDecorations.card(
              color: AppTheme.surfaceElevated,
              borderColor: AppTheme.borderSubtle,
              radius: 10,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: color)),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: AppTheme.textMuted, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
        );

    return Column(
      children: [
        Row(
          children: [
            statBox('Views', '$views', AppTheme.primary),
            const SizedBox(width: 8),
            statBox('Likes', '$likes', AppTheme.accent),
            const SizedBox(width: 8),
            statBox('Comments', '$commentsCount', AppTheme.accentBlue),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            statBox('Inquiries', '$inquiries', AppTheme.warning),
            const SizedBox(width: 8),
            statBox('Conversions', '$conversions', AppTheme.success),
            const SizedBox(width: 8),
            statBox('Unread', '$unread', AppTheme.textSecondary),
          ],
        ),
      ],
    );
  }

  Widget _buildCommentCard(Json cm) {
    final cid = jStrOr(cm['id'], '');
    final author = jStrOr(cm['authorName'], 'User');
    final profileUrl = jStr(cm['profileUrl']);
    final text = jStrOr(cm['text'], '');
    final bucket = jStrOr(cm['bucket'], 'GENERAL');
    final autoReplied = jBool(cm['autoReplied']);
    final autoReplyText = jStr(cm['autoReplyText']);
    final dmSent = jBool(cm['dmSent']);
    final createdAt = jDate(cm['createdAt']);
    final isReplying = _replyingCommentId == cid;
    final liked = _likedIds.contains(cid);
    final liking = _likingIds.contains(cid);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SectionCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                InkWell(
                  onTap: () => _openProfile(profileUrl),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '@$author',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: profileUrl != null ? AppTheme.primary : AppTheme.textPrimary,
                        ),
                      ),
                      if (profileUrl != null) ...[
                        const SizedBox(width: 3),
                        Icon(Icons.open_in_new_rounded, size: 12, color: AppTheme.primary),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (bucket != 'GENERAL')
                  StatusChip(
                    label: bucket,
                    color: bucket == 'LEAD' ? AppTheme.success : AppTheme.accent,
                  ),
                const Spacer(),
                if (createdAt != null)
                  Text(timeAgo(createdAt), style: TextStyle(fontSize: 11, color: AppTheme.textMuted)),
              ],
            ),
            const SizedBox(height: 6),
            Text(text, style: const TextStyle(fontSize: 13, height: 1.35)),
            if (autoReplied || dmSent) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.success.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  autoReplyText != null && autoReplyText.isNotEmpty
                      ? 'Auto-replied: "$autoReplyText"${dmSent ? ' + DM sent' : ''}'
                      : 'Handled by Automation${dmSent ? ' + DM sent' : ''}',
                  style: TextStyle(fontSize: 11, color: AppTheme.success, fontWeight: FontWeight.w600),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton.icon(
                  onPressed: liking ? null : () => _likeComment(cid),
                  icon: liking
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(
                          liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                          size: 16,
                          color: liked ? AppTheme.error : AppTheme.textSecondary,
                        ),
                  label: Text(liked ? 'Liked' : 'Like', style: const TextStyle(fontSize: 12)),
                ),
                TextButton.icon(
                  onPressed: () {
                    setState(() {
                      _replyingCommentId = isReplying ? null : cid;
                      _replyCtl.clear();
                    });
                  },
                  icon: const Icon(Icons.reply_rounded, size: 16),
                  label: const Text('Reply', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            if (isReplying) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  IconButton(
                    tooltip: 'Draft AI Reply',
                    onPressed: _draftingAi ? null : () => _draftAiReply(cm),
                    icon: _draftingAi
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const AiBrandIcon(size: 20, withBadge: false),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _replyCtl,
                      minLines: 1,
                      maxLines: 3,
                      decoration: fieldDecoration('Write a public reply...'),
                    ),
                  ),
                  IconButton(
                    onPressed: _sendingReply ? null : () => _sendReply(cid),
                    icon: _sendingReply
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : Icon(Icons.send_rounded, color: AppTheme.primary),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
