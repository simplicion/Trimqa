import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ai/ai_inference_router.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/ai_brand_icon.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/universal_skeleton.dart';
import '../../data/models/engagement_rule.dart';
import '../../data/models/inbox.dart';
import 'ai_inbox_settings_sheet.dart';
import '../../data/models/platform.dart';
import '../dashboard/studio_dashboard_screen.dart';
import '../projects/project_provider.dart';

class InboxFilter {
  InboxFilter({this.projectId, this.platform, this.unreadOnly = false, this.search = ''});
  final String? projectId;
  final String? platform;
  final bool unreadOnly;
  final String search;

  @override
  bool operator ==(Object other) =>
      other is InboxFilter && other.projectId == projectId && other.platform == platform && other.unreadOnly == unreadOnly && other.search == search;

  @override
  int get hashCode => Object.hash(projectId, platform, unreadOnly, search);
}

final conversationsProvider = FutureProvider.autoDispose.family<List<Conversation>, InboxFilter>((ref, f) {
  return ref.watch(socialApiProvider).listConversations(
        projectId: f.projectId,
        platform: f.platform,
        isRead: f.unreadOnly ? false : null,
        search: f.search,
      );
});

final conversationProvider = FutureProvider.autoDispose.family<Conversation, String>((ref, id) {
  return ref.watch(socialApiProvider).getConversation(id);
});

/// Inbox tab: comments and DMs for the active project.
class InboxScreen extends ConsumerWidget {
  const InboxScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: workspaceAppBar(context, ref),
      body: ConversationList(projectId: ref.watch(activeProjectProvider).valueOrNull?.id),
    );
  }
}

/// Filterable conversation list; also used as the project workspace Inbox tab.
class ConversationList extends ConsumerStatefulWidget {
  const ConversationList({super.key, required this.projectId});
  final String? projectId;

  @override
  ConsumerState<ConversationList> createState() => _ConversationListState();
}

class _ConversationListState extends ConsumerState<ConversationList> {
  SocialPlatform? _platform;
  bool _unread = false;
  String _search = '';
  final _searchCtl = TextEditingController();
  bool _syncing = false;

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _handleSync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    final f = InboxFilter(projectId: widget.projectId, platform: _platform?.id, unreadOnly: _unread, search: _search);
    try {
      final res = await ref.read(socialApiProvider).syncInbox(
            projectId: widget.projectId,
            platform: _platform?.id,
          );
      ref.invalidate(conversationsProvider(f));
      if (widget.projectId != null) {
        ref.invalidate(projectDashboardProvider(widget.projectId!));
      }
      if (mounted) {
        if (res.synced > 0) {
          showSuccess(context, 'Synced ${res.synced} message${res.synced == 1 ? '' : 's'} from connected accounts');
        } else {
          showInfo(context, 'Inbox is up to date');
        }
      }
    } catch (e) {
      if (mounted) {
        showError(context, e);
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _openAiReplyAllModal(BuildContext context, InboxFilter f, List<Conversation> conversations) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _AiReplyAllModal(
        projectId: widget.projectId,
        platform: _platform?.id,
        conversations: conversations,
        onSuccess: () {
          ref.invalidate(conversationsProvider(f));
          if (widget.projectId != null) {
            ref.invalidate(projectDashboardProvider(widget.projectId!));
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final f = InboxFilter(projectId: widget.projectId, platform: _platform?.id, unreadOnly: _unread, search: _search);
    final list = ref.watch(conversationsProvider(f));
    final unreadCount = ref.watch(unreadInboxCountProvider);
    return Column(children: [
      Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: TextField(
          controller: _searchCtl,
          textInputAction: TextInputAction.search,
          onSubmitted: (v) => setState(() => _search = v.trim()),
          decoration: fieldDecoration('Search people and messages',
              suffix: IconButton(icon: Icon(Icons.search_rounded), onPressed: () => setState(() => _search = _searchCtl.text.trim()))),
        ),
      ),
      SizedBox(
        height: 52,
        child: ListView(scrollDirection: Axis.horizontal, padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8), children: [
          ActionChip(
            avatar: _syncing
                ? SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.accent))
                : Icon(Icons.sync_rounded, size: 16, color: AppTheme.accent),
            label: Text(_syncing ? 'Syncing...' : 'Sync inbox'),
            tooltip: 'Pull recent DMs and comments from connected accounts',
            onPressed: _syncing ? null : () => _handleSync(),
          ),
          SizedBox(width: 8),
          ActionChip(
            avatar: const AiBrandIcon(size: 18, borderRadius: 5),
            label: const Text('Auto-DM'),
            tooltip: 'Configure Auto-DM for inbound messages',
            onPressed: () => showAiInboxSettings(context, projectId: widget.projectId),
          ),
          SizedBox(width: 8),
          FilterChip(
            label: Text(unreadCount > 0 ? 'Unread ($unreadCount)' : 'Unread'),
            selected: _unread,
            onSelected: (v) => setState(() => _unread = v),
          ),
          SizedBox(width: 8),
          ChoiceChip(label: Text('All channels'), selected: _platform == null, onSelected: (_) => setState(() => _platform = null)),
          for (final p in SocialPlatform.messagingPlatforms)
            Padding(
              padding: EdgeInsets.only(left: 8),
              child: ChoiceChip(
                avatar: Icon(p.icon, size: 16, color: p.color),
                label: Text(p.label),
                selected: _platform == p,
                onSelected: (_) => setState(() => _platform = p),
              ),
            ),
        ]),
      ),

      // Clean AI Reply All Action Card
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: AppTheme.surfaceElevated,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.primary.withValues(alpha: 0.32)),
          ),
          child: Row(
            children: [
              const AiBrandIcon(size: 36, borderRadius: 10),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        const Flexible(
                          child: Text(
                            'AI Reply All',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                        ),
                        if (unreadCount > 0) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.primary.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: AppTheme.primary.withValues(alpha: 0.35)),
                            ),
                            child: Text(
                              '$unreadCount unread',
                              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppTheme.primary),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Select chats or reply to all in your brand voice',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppTheme.textSecondary,
                            fontSize: 12,
                            height: 1.3,
                          ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                onPressed: () => _openAiReplyAllModal(
                  context,
                  f,
                  list.valueOrNull ?? const <Conversation>[],
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  minimumSize: const Size(0, 38),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                child: const Text('Reply All', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
              ),
            ],
          ),
        ),
      ),

      Expanded(
        child: AsyncBody<List<Conversation>>(
          value: list,
          skeleton: SkeletonType.chat,
          onRetry: () => ref.invalidate(conversationsProvider(f)),
          isEmpty: (l) => l.isEmpty,
          empty: EmptyView(
            icon: Icons.forum_rounded,
            title: _unread || _platform != null || _search.isNotEmpty ? 'No matching conversations' : 'Inbox zero',
            message: 'Comments and DMs from linked channels appear here.',
            actionLabel: widget.projectId == null ? null : 'Manage social accounts',
            onAction: widget.projectId == null ? null : () => context.push('/projects/${widget.projectId}/accounts'),
          ),
          builder: (items) => RefreshIndicator(
            onRefresh: () async {
              await _handleSync();
              ref.invalidate(conversationsProvider(f));
            },
            child: ListView.separated(
              padding: EdgeInsets.fromLTRB(8, 0, 8, 96),
              itemCount: items.length,
              separatorBuilder: (_, _) => Divider(height: 1, color: AppTheme.borderSubtle),
              itemBuilder: (_, i) {
                final c = items[i];
                return ListTile(
                  minVerticalPadding: 12,
                  onTap: () => context.push('/inbox/${c.id}'),
                  leading: GestureDetector(
                    onTap: () async {
                      final appUri = c.profileAppUri;
                      final webUrl = c.profileWebUrl;
                      if (appUri != null) {
                        try {
                          final uri = Uri.parse(appUri);
                          if (await canLaunchUrl(uri)) {
                            await launchUrl(uri, mode: LaunchMode.externalApplication);
                            return;
                          }
                        } catch (_) {}
                      }
                      if (webUrl != null) {
                        try {
                          final uri = Uri.parse(webUrl);
                          await launchUrl(uri, mode: LaunchMode.externalApplication);
                          return;
                        } catch (_) {}
                      }
                      context.push('/inbox/${c.id}');
                    },
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        CircleAvatar(
                          radius: 22,
                          backgroundColor: c.platform.color.withValues(alpha: 0.15),
                          backgroundImage: NetworkImage(c.displayAvatarUrl),
                          onBackgroundImageError: (_, __) {},
                          child: Text(
                            c.participantName.isNotEmpty ? c.participantName[0].toUpperCase() : '?',
                            style: TextStyle(fontWeight: FontWeight.bold, color: c.platform.color),
                          ),
                        ),
                        Positioned(
                          right: -2,
                          bottom: -2,
                          child: Container(
                            padding: const EdgeInsets.all(1.5),
                            decoration: BoxDecoration(color: AppTheme.surface, shape: BoxShape.circle),
                            child: Container(
                              padding: const EdgeInsets.all(2.5),
                              decoration: BoxDecoration(color: c.platform.color, shape: BoxShape.circle),
                              child: Icon(c.platform.icon, color: Colors.white, size: 9),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          c.participantName,
                          style: TextStyle(fontWeight: c.isRead ? FontWeight.w500 : FontWeight.w800),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (c.aiAnswers)
                        Container(
                          margin: const EdgeInsets.only(right: 4),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppTheme.accent.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const AiBrandIcon(size: 14, withBadge: false),
                              const SizedBox(width: 4),
                              Text('AI Active', style: TextStyle(fontSize: 10, color: AppTheme.accent, fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      if (c.isHotLead)
                        Padding(
                          padding: EdgeInsets.only(right: 4),
                          child: Container(
                            padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: AppTheme.success.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(4)),
                            child: Text(
                              c.leadStage == 'handoff' ? 'Wants to talk' : 'Lead${c.leadScore == null ? '' : ' ${c.leadScore}'}',
                              style: TextStyle(fontSize: 10, color: AppTheme.success, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                      if (c.isHumanTakeover)
                        Container(
                          padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppTheme.warning.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text('Takeover', style: TextStyle(fontSize: 10, color: AppTheme.warning, fontWeight: FontWeight.bold)),
                        ),
                    ],
                  ),
                  subtitle: Text(c.lastMessageSnippet ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(timeAgo(c.lastMessageAt), style: Theme.of(context).textTheme.labelSmall),
                    if (!c.isRead) ...[
                      SizedBox(height: 4),
                      Container(width: 8, height: 8, decoration: BoxDecoration(color: AppTheme.primary, shape: BoxShape.circle)),
                    ],
                    if (c.convertedLeadId != null) Icon(Icons.person_pin_rounded, size: 14, color: AppTheme.success),
                  ]),
                );
              },
            ),
          ),
        ),
      ),
    ]);
  }
}

class _AiReplyAllModal extends ConsumerStatefulWidget {
  const _AiReplyAllModal({
    this.projectId,
    this.platform,
    required this.conversations,
    required this.onSuccess,
  });
  final String? projectId;
  final String? platform;
  final List<Conversation> conversations;
  final VoidCallback onSuccess;

  @override
  ConsumerState<_AiReplyAllModal> createState() => _AiReplyAllModalState();
}

class _AiReplyAllModalState extends ConsumerState<_AiReplyAllModal> {
  final Set<String> _selectedIds = {};
  bool _inReviewStep = false;
  bool _loading = false;
  bool _dispatching = false;
  List<BatchAiReplySuggestion> _suggestions = const [];
  Object? _error;

  @override
  void initState() {
    super.initState();
    final unread = widget.conversations.where((c) => !c.isRead).map((c) => c.id).toSet();
    if (unread.isNotEmpty) {
      _selectedIds.addAll(unread);
    } else {
      _selectedIds.addAll(widget.conversations.map((c) => c.id));
    }
  }

  Future<void> _generateForSelected({required bool autoSend}) async {
    if (_selectedIds.isEmpty) {
      showError(context, 'Select at least one chat first');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _inReviewStep = true;
    });
    try {
      await ref.read(aiSettingsRepositoryProvider).ensureLoaded();
      await ref.read(localModelManagerProvider).ensureReady();
      final router = ref.read(aiInferenceRouterProvider);

      Future<List<BatchAiReplySuggestion>> generateLocally() async {
        final selectedChats = widget.conversations.where((c) => _selectedIds.contains(c.id)).toList();
        final localDrafts = <BatchAiReplySuggestion>[];
        for (final c in selectedChats) {
          final routed = await router.complete(
            systemPrompt:
                'Draft 1 concise, helpful ${c.platform.label} DM reply (no emojis, max 2 sentences) for @${c.participantHandle ?? c.participantName}. Return JSON: {"reply":"..."}',
            userPrompt: c.lastMessageSnippet ?? 'Hello',
            expectJson: true,
            temperature: 0.6,
            maxOutputTokens: 200,
          );
          final parsed = AiInferenceRouter.decodeJsonObjectOrNull(routed.text);
          final text = parsed?['reply']?.toString().trim() ?? routed.text.trim();
          localDrafts.add(BatchAiReplySuggestion(
            conversationId: c.id,
            platform: c.platform.id,
            participantHandle: c.participantHandle ?? c.participantName,
            lastCustomerMessage: c.lastMessageSnippet ?? '',
            suggestedReply: text,
            tone: parsed?['tone']?.toString() ?? 'helpful',
            canSend: true,
          ));
        }
        return localDrafts;
      }

      List<BatchAiReplySuggestion> items;
      if (router.shouldUseDirectLocalOrByok) {
        items = await generateLocally();
      } else {
        try {
          items = await ref.read(socialApiProvider).getAiReplyAllSuggestions(
                projectId: widget.projectId,
                platform: widget.platform,
                limit: _selectedIds.length.clamp(1, 50),
                conversationIds: _selectedIds.toList(),
              );
        } catch (e) {
          if (ref.read(localModelManagerProvider).state.hasUsableLocalModel) {
            items = await generateLocally();
          } else {
            rethrow;
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _suggestions = items;
        _loading = false;
      });
      if (autoSend && items.any((s) => s.selected && s.canSend)) {
        await _dispatch();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<void> _dispatch() async {
    final selected = _suggestions.where((s) => s.selected).toList();
    if (selected.isEmpty) {
      showError(context, 'No replies selected');
      return;
    }

    setState(() => _dispatching = true);
    try {
      final payload = selected
          .map((s) => {
                'conversationId': s.conversationId,
                'replyText': s.suggestedReply,
              })
          .toList();

      final res = await ref.read(socialApiProvider).dispatchAiReplyAll(payload);
      if (!mounted) return;
      final results = (res['results'] as List?)?.whereType<Map>().toList() ?? [];
      final notSent = <String, String>{};
      for (final r in results) {
        if (r['status'] == 'sent') continue;
        final retry = r['retryAfterMs'] is num ? ' (retry in ${((r['retryAfterMs'] as num) / 1000).ceil()}s)' : '';
        notSent['${r['conversationId']}'] = r['status'] == 'rate_limited' ? 'Rate limited$retry' : '${r['error'] ?? 'Not sent'}';
      }
      final sent = res['dispatched'] is num ? res['dispatched'] as num : 0;
      widget.onSuccess();
      if (notSent.isEmpty) {
        showInfo(context, 'Sent $sent AI replies', color: AppTheme.success);
        Navigator.of(context).pop();
      } else {
        setState(() {
          _suggestions.removeWhere((s) => s.selected && !notSent.containsKey(s.conversationId));
          for (final s in _suggestions) {
            s.dispatchError = notSent[s.conversationId];
          }
        });
        showError(context, 'Sent $sent, ${notSent.length} not sent. Review them below.');
      }
    } catch (e) {
      if (mounted) showError(context, 'Failed to dispatch: $e');
    } finally {
      if (mounted) setState(() => _dispatching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chats = widget.conversations;
    final allChatsSelected = chats.isNotEmpty && _selectedIds.length == chats.length;
    final selectedDraftCount = _suggestions.where((s) => s.selected).length;

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppTheme.border, borderRadius: BorderRadius.circular(2)))),
          const SizedBox(height: 12),
          Row(
            children: [
              const AiBrandIcon(size: 28, borderRadius: 8),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _inReviewStep ? 'Review AI Replies' : 'Select Chats for AI Reply',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
              if (!_inReviewStep && chats.isNotEmpty)
                TextButton(
                  onPressed: () {
                    setState(() {
                      if (allChatsSelected) {
                        _selectedIds.clear();
                      } else {
                        _selectedIds.addAll(chats.map((c) => c.id));
                      }
                    });
                  },
                  child: Text(allChatsSelected ? 'Deselect All' : 'Select All'),
                ),
              if (_inReviewStep && !_loading && _suggestions.isNotEmpty)
                TextButton(
                  onPressed: () {
                    final allSelected = _suggestions.every((s) => s.selected);
                    setState(() {
                      for (final s in _suggestions) {
                        s.selected = !allSelected;
                      }
                    });
                  },
                  child: Text(_suggestions.every((s) => s.selected) ? 'Deselect All' : 'Select All'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _inReviewStep
                ? 'AI drafted responses in your Brand Voice. Review or send immediately.'
                : 'Choose specific conversations or select all to reply automatically with 180 AI.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.textSecondary),
          ),
          Divider(height: 20, color: AppTheme.borderSubtle),

          if (!_inReviewStep) ...[
            Expanded(
              child: chats.isEmpty
                  ? EmptyView(
                      icon: Icons.mark_chat_read_rounded,
                      title: 'No chats available',
                      message: 'Sync your inbox first to select conversations.',
                      actionLabel: 'Close',
                      onAction: () => Navigator.pop(context),
                    )
                  : ListView.separated(
                      itemCount: chats.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (_, i) {
                        final c = chats[i];
                        final checked = _selectedIds.contains(c.id);
                        return InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            setState(() {
                              if (checked) {
                                _selectedIds.remove(c.id);
                              } else {
                                _selectedIds.add(c.id);
                              }
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            decoration: BoxDecoration(
                              color: AppTheme.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: checked ? AppTheme.primary.withValues(alpha: 0.45) : AppTheme.borderSubtle,
                              ),
                            ),
                            child: Row(
                              children: [
                                Checkbox(
                                  value: checked,
                                  activeColor: AppTheme.primary,
                                  onChanged: (v) {
                                    setState(() {
                                      if (v == true) {
                                        _selectedIds.add(c.id);
                                      } else {
                                        _selectedIds.remove(c.id);
                                      }
                                    });
                                  },
                                ),
                                CircleAvatar(
                                  radius: 18,
                                  backgroundColor: c.platform.color.withValues(alpha: 0.15),
                                  child: Icon(c.platform.icon, size: 16, color: c.platform.color),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              c.participantName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: c.isRead ? FontWeight.w600 : FontWeight.w800,
                                                fontSize: 13,
                                              ),
                                            ),
                                          ),
                                          if (!c.isRead)
                                            Container(
                                              width: 7,
                                              height: 7,
                                              margin: const EdgeInsets.only(left: 6),
                                              decoration: BoxDecoration(color: AppTheme.primary, shape: BoxShape.circle),
                                            ),
                                        ],
                                      ),
                                      if ((c.lastMessageSnippet ?? '').isNotEmpty)
                                        Text(
                                          c.lastMessageSnippet!,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _selectedIds.isEmpty ? null : () => _generateForSelected(autoSend: false),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: Text('Review (${_selectedIds.length})'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    onPressed: _selectedIds.isEmpty ? null : () => _generateForSelected(autoSend: true),
                    icon: const Icon(Icons.bolt_rounded, size: 18),
                    label: Text('Auto-Reply (${_selectedIds.length})'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      minimumSize: const Size.fromHeight(46),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ],
            ),
          ] else ...[
            Expanded(
              child: _loading
                  ? const UniversalSkeleton(type: SkeletonType.chat)
                  : _error != null
                      ? ErrorView(error: _error!, onRetry: () => _generateForSelected(autoSend: false))
                      : _suggestions.isEmpty
                          ? EmptyView(
                              icon: Icons.mark_chat_read_rounded,
                              title: 'Nothing waiting for a reply',
                              message: 'None of the selected conversations need a reply.',
                              actionLabel: 'Back',
                              onAction: () => setState(() => _inReviewStep = false),
                            )
                          : ListView.separated(
                              itemCount: _suggestions.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 12),
                              itemBuilder: (_, i) {
                                final item = _suggestions[i];
                                return Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: AppTheme.surface,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: item.selected ? AppTheme.primary.withValues(alpha: 0.4) : AppTheme.borderSubtle,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Checkbox(
                                            value: item.selected,
                                            activeColor: AppTheme.primary,
                                            onChanged: (v) => setState(() => item.selected = v ?? false),
                                          ),
                                          Expanded(
                                            child: Text(
                                              '@${item.participantHandle}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: AppTheme.primary.withValues(alpha: 0.1),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(item.tone, style: TextStyle(fontSize: 10, color: AppTheme.primary)),
                                          ),
                                        ],
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.only(left: 48, right: 8, bottom: 8),
                                        child: Text(
                                          'Inquiry: "${item.lastCustomerMessage}"',
                                          style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: AppTheme.textSecondary),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.only(left: 48),
                                        child: TextFormField(
                                          initialValue: item.suggestedReply,
                                          maxLines: 2,
                                          onChanged: (v) => item.suggestedReply = v,
                                          style: const TextStyle(fontSize: 12),
                                          decoration: fieldDecoration('Draft AI Reply'),
                                        ),
                                      ),
                                      if ((item.dispatchError ?? item.blockedReason) != null)
                                        Padding(
                                          padding: const EdgeInsets.only(left: 48, top: 4),
                                          child: Text(
                                            item.dispatchError ?? 'Cannot send: ${item.blockedReason}',
                                            style: TextStyle(fontSize: 11, color: AppTheme.error),
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                OutlinedButton(
                  onPressed: _dispatching ? null : () => setState(() => _inReviewStep = false),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Back'),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: (_dispatching || _suggestions.isEmpty || selectedDraftCount == 0) ? null : _dispatch,
                    icon: _dispatching
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : const Icon(Icons.send_rounded),
                    label: Text(_dispatching ? 'Sending...' : 'Approve & send ($selectedDraftCount)'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      minimumSize: const Size.fromHeight(48),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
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
