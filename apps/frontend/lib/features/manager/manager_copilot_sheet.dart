import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/providers.dart';
import '../../core/routing/app_navigation.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/ai_brand_icon.dart';
import '../../core/widgets/common.dart';
import '../../data/models/manager_chat.dart';
import '../projects/project_provider.dart';

const kManagerGreeting = 'Trimqa Manager ready. Ask anything about posts, calendars, renders, library, or growth targets.';

/// Helper to show the 180 Manager AI Copilot from any screen.
void show180ManagerCopilot(BuildContext context, {String? projectId}) {
  showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => ManagerCopilotSheet(projectId: projectId),
  );
}

class ManagerCopilotSheet extends ConsumerStatefulWidget {
  const ManagerCopilotSheet({super.key, this.projectId});
  final String? projectId;

  @override
  ConsumerState<ManagerCopilotSheet> createState() => _ManagerCopilotSheetState();
}

class _ManagerCopilotSheetState extends ConsumerState<ManagerCopilotSheet> {
  final _inputCtl = TextEditingController();
  final _scrollCtl = ScrollController();
  final List<ManagerChatMessage> _messages = [];
  bool _thinking = false;
  bool _drawerOpen = false;
  bool _loadingConvs = false;
  Object? _convsError;
  List<Map<String, dynamic>> _convs = const [];
  /// Assigned by the server on the first reply; null starts a new conversation (cross-chat context stays intact!).
  String? _conversationId;

  String? get _effectiveProjectId => widget.projectId ?? ref.read(activeProjectProvider).valueOrNull?.id;

  @override
  void initState() {
    super.initState();
    _resetToGreeting();
    WidgetsBinding.instance.addPostFrameCallback((_) => _restoreLatestConversation(_effectiveProjectId));
  }

  @override
  void didUpdateWidget(covariant ManagerCopilotSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.projectId != widget.projectId) {
      setState(() {
        _conversationId = null;
        _resetToGreeting();
      });
      _restoreLatestConversation(_effectiveProjectId);
    }
  }

  void _resetToGreeting() {
    _messages
      ..clear()
      ..add(ManagerChatMessage(senderType: 'manager', content: kManagerGreeting));
  }

  Future<void> _loadConversation(String id) async {
    try {
      final rows = await ref.read(socialApiProvider).getManagerMessages(id, projectId: _effectiveProjectId);
      if (!mounted) return;
      if (rows.isEmpty) {
        setState(() {
          _conversationId = id;
          _resetToGreeting();
        });
        return;
      }
      setState(() {
        _conversationId = id;
        _messages
          ..clear()
          ..addAll(rows.map((m) {
            final rawActions = m['suggestedActions'];
            final actions = rawActions is List
                ? rawActions
                    .whereType<Map>()
                    .map((a) => ManagerActionModel.fromJson(a.cast<String, dynamic>()))
                    .toList()
                : const <ManagerActionModel>[];
            final agentStr = m['delegatedAgent'] as String?;
            final agents = agentStr != null && agentStr.isNotEmpty
                ? agentStr.split(',').where((s) => s.trim().isNotEmpty).toList()
                : const <String>[];
            return ManagerChatMessage(
              senderType: '${m['senderType'] ?? 'manager'}',
              content: '${m['content'] ?? ''}',
              intent: m['intent'] as String?,
              delegatedAgents: agents,
              suggestedActions: actions,
            );
          }));
      });
      _scrollToBottom();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _restoreLatestConversation(String? projectId) async {
    if (!mounted) return;
    try {
      final convs = await ref.read(socialApiProvider).listManagerConversations(projectId: projectId);
      if (!mounted || convs.isEmpty) return;
      final latestId = '${convs.first['id'] ?? ''}';
      if (latestId.isEmpty) return;
      await _loadConversation(latestId);
    } catch (_) {
      // Keep greeting gracefully if offline or conversation API unavailable.
    }
  }

  void _startNewChat() {
    setState(() {
      _conversationId = null;
      _drawerOpen = false;
      _resetToGreeting();
    });
    showInfo(context, 'New chat started — workspace memory stays intact');
  }

  Future<void> _loadConversationsList() async {
    if (!mounted) return;
    setState(() {
      _loadingConvs = true;
      _convsError = null;
    });
    try {
      final rows = await ref.read(socialApiProvider).listManagerConversations(projectId: _effectiveProjectId);
      if (!mounted) return;
      setState(() {
        _convs = rows;
        _loadingConvs = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _convsError = e;
        _loadingConvs = false;
      });
    }
  }

  void _toggleDrawer() {
    final next = !_drawerOpen;
    setState(() => _drawerOpen = next);
    if (next) {
      _loadConversationsList();
    }
  }

  Future<void> _renameConv(Map<String, dynamic> conv) async {
    final id = '${conv['id'] ?? ''}';
    final current = '${conv['title'] ?? ''}';
    final next = await promptText(context, title: 'Rename chat', label: 'Title', initial: current, action: 'Save');
    if (next == null || next.trim().isEmpty || !mounted) return;
    try {
      await ref.read(socialApiProvider).renameManagerConversation(id, next.trim(), projectId: _effectiveProjectId);
      await _loadConversationsList();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _deleteConv(Map<String, dynamic> conv) async {
    final id = '${conv['id'] ?? ''}';
    final ok = await confirm(
      context,
      title: 'Delete chat?',
      message: 'This chat history will be deleted permanently.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await ref.read(socialApiProvider).deleteManagerConversation(id, projectId: _effectiveProjectId);
      if (!mounted) return;
      if (_conversationId == id) {
        setState(() {
          _conversationId = null;
          _resetToGreeting();
        });
      }
      await _loadConversationsList();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  void dispose() {
    _inputCtl.dispose();
    _scrollCtl.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtl.hasClients) {
        _scrollCtl.animateTo(
          _scrollCtl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _sendMessage(String text) async {
    final query = text.trim();
    if (query.isEmpty || _thinking) return;

    _inputCtl.clear();
    setState(() {
      _messages.add(ManagerChatMessage(senderType: 'user', content: query));
      _thinking = true;
    });
    _scrollToBottom();

    final effectiveProjectId = _effectiveProjectId;
    try {
      final res = await ref.read(socialApiProvider).chatWithManager(
            message: query,
            projectId: effectiveProjectId,
            conversationId: _conversationId,
          );

      if (mounted) {
        if (effectiveProjectId != null) {
          ref.invalidate(projectMilestonesProvider(effectiveProjectId));
        }
        setState(() {
          _thinking = false;
          if (res.conversationId.isNotEmpty) _conversationId = res.conversationId;
          _messages.add(
            ManagerChatMessage(
              senderType: 'manager',
              content: res.reply,
              intent: res.intent,
              delegatedAgents: res.delegatedAgents,
              suggestedActions: res.suggestedActions,
            ),
          );
        });
        _scrollToBottom();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _thinking = false;
          _messages.add(
            ManagerChatMessage(
              senderType: 'manager',
              content: errorText(e),
              suggestedActions: const [],
            ),
          );
        });
        _scrollToBottom();
      }
    }
  }

  Future<void> _handleAction(ManagerActionModel act) async {
    if (act.type == 'quick_reply') {
      final prompt = act.payload['text'] as String? ?? act.label;
      await _sendMessage(prompt);
      return;
    }

    if (act.type == 'open_inbox_conversation' || act.type == 'open_deal_inbox') {
      Navigator.of(context).pop();
      final convId = act.payload['conversationId'] as String?;
      if (convId != null && convId.isNotEmpty) {
        context.push('/inbox?conversationId=$convId');
      } else {
        context.push('/inbox');
      }
      return;
    }

    if (act.type == 'open_calendar') {
      final router = GoRouter.maybeOf(context);
      Navigator.of(context).pop();
      final calId = act.payload['calendarId'] as String?;
      if (calId != null && calId.isNotEmpty) {
        navigateToAppRoute(context, '/planner/$calId', router: router);
      } else {
        navigateToAppRoute(context, '/planner', router: router);
      }
      return;
    }

    if (act.type == 'open_posts') {
      final router = GoRouter.maybeOf(context);
      final postId = act.payload['postId'] as String?;
      final filter = act.payload['filter'] as String?;
      final pId = (act.payload['projectId'] as String?) ?? _effectiveProjectId;
      Navigator.of(context).pop();
      if (postId != null && postId.isNotEmpty) {
        navigateToAppRoute(context, '/posts/$postId', router: router);
      } else if (pId != null && pId.isNotEmpty) {
        final tab = filter == 'scheduled' ? 'publishing' : 'content';
        navigateToAppRoute(context, '/projects/$pId/$tab', router: router);
      }
      return;
    }

    if (act.type == 'open_studio') {
      final router = GoRouter.maybeOf(context);
      Navigator.of(context).pop();
      navigateToAppRoute(context, '/studio', router: router);
      return;
    }

    if (act.type == 'open_library') {
      final router = GoRouter.maybeOf(context);
      final folderId = act.payload['folderId'] as String?;
      Navigator.of(context).pop();
      navigateToLibraryFolder(context, ref, folderId: folderId, router: router);
      return;
    }

    if (act.type == 'open_engagement') {
      final router = GoRouter.maybeOf(context);
      Navigator.of(context).pop();
      navigateToAppRoute(context, '/engagement', router: router);
      return;
    }

    final msg = switch (act.type) {
      'update_calendar' =>
        "Rewrite this month's upcoming calendar pieces around \"${act.payload['format'] ?? ''}\"? Shot, in-review and published pieces are kept.",
      'create_milestone' => 'Create milestone "${act.payload['title'] ?? ''}"?',
      'update_milestone' => 'Update this milestone?',
      'delete_milestone' => 'Delete this milestone?',
      _ => 'Save this editing rule for the AI Director: "${act.payload['rule'] ?? ''}"?',
    };

    final ok = await confirm(context, title: act.label, message: msg, action: 'Apply');
    if (!ok || !mounted) return;

    setState(() => _thinking = true);
    final res = await guarded(
      context,
      () => ref.read(socialApiProvider).executeManagerAction({
        'type': act.type,
        'payload': {
          ...act.payload,
          if (act.payload['projectId'] == null) 'projectId': _effectiveProjectId,
        },
      }, conversationId: _conversationId),
    );
    if (!mounted) return;
    setState(() => _thinking = false);

    if (res != null) {
      final pId = _effectiveProjectId;
      if (pId != null) ref.invalidate(projectMilestonesProvider(pId));
      final result = res['result'] is Map ? res['result'] as Map : const {};
      final applied = (result['rulesApplied'] as List?)?.map((e) => '$e').toList() ?? const <String>[];
      final updated = (result['updated'] as List?)?.whereType<Map>().map((u) => '${u['headline']}').toList();
      final failed = (result['failed'] as List?)?.length ?? 0;
      final remaining = (result['remaining'] as num?)?.toInt() ?? 0;
      showInfo(context, 'Done', color: AppTheme.success);
      setState(() {
        _messages.add(
          ManagerChatMessage(
            senderType: 'manager',
            content: updated != null
                ? 'Updated ${updated.length} calendar piece(s)${updated.isEmpty ? '' : ':\n• ${updated.join('\n• ')}'}'
                    '${failed > 0 ? '\n$failed could not be rewritten (only autopilot pieces can be).' : ''}'
                    '${remaining > 0 ? '\n$remaining more remain: run the action again to continue.' : ''}'
                : applied.isEmpty
                    ? '${act.label}: done.'
                    : 'Saved for the AI Director:\n• ${applied.join('\n• ')}',
          ),
        );
      });
      _scrollToBottom();
    }
  }

  /// Renders simple `**bold**` inline markdown cleanly without literal asterisks.
  Widget _richText(String text, TextStyle base) {
    final spans = <TextSpan>[];
    final re = RegExp(r'\*\*(.+?)\*\*');
    int cursor = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > cursor) spans.add(TextSpan(text: text.substring(cursor, m.start)));
      spans.add(TextSpan(text: m.group(1), style: base.copyWith(fontWeight: FontWeight.w700)));
      cursor = m.end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor)));
    return Text.rich(TextSpan(style: base, children: spans));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sheetHeight = MediaQuery.of(context).size.height * 0.90;
    return Material(
      color: cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: cs.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: sheetHeight,
        child: Stack(
          children: [
            Column(
              children: [
                Center(
                  child: Container(
                    margin: const EdgeInsets.only(top: 10, bottom: 6),
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(color: cs.outline, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    children: [
                      IconButton(
                        key: const Key('manager.menu'),
                        tooltip: 'Chats menu',
                        icon: Icon(
                          _drawerOpen ? Icons.menu_open_rounded : Icons.menu_rounded,
                          size: 22,
                          color: cs.onSurfaceVariant,
                        ),
                        onPressed: _toggleDrawer,
                      ),
                      const AiBrandIcon(size: 30, borderRadius: 9),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          'Trimqa Manager',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: cs.onSurface),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        icon: Icon(Icons.close_rounded, size: 20, color: cs.onSurfaceVariant),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: cs.outline),

                Expanded(
                  child: ListView.builder(
                    controller: _scrollCtl,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    itemCount: _messages.length,
                    itemBuilder: (context, index) => _buildMessageBubble(_messages[index], cs),
                  ),
                ),

                if (_thinking)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.primary),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Checking workspace…',
                          style: TextStyle(fontSize: 11.5, fontStyle: FontStyle.italic, color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),

                SafeArea(
                  top: false,
                  child: Container(
                    padding: EdgeInsets.only(
                      left: 16,
                      right: 16,
                      top: 8,
                      bottom: MediaQuery.of(context).viewInsets.bottom + 12,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      border: Border(top: BorderSide(color: cs.outline)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _inputCtl,
                            onSubmitted: _sendMessage,
                            textInputAction: TextInputAction.send,
                            style: TextStyle(fontSize: 13.5, color: cs.onSurface),
                            decoration: InputDecoration(
                              hintText: 'Ask Trimqa Manager…',
                              hintStyle: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                              filled: true,
                              fillColor: cs.surface,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: cs.outline),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: cs.outline),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: AppTheme.primary),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          icon: const Icon(Icons.send_rounded, size: 18),
                          style: IconButton.styleFrom(
                            backgroundColor: AppTheme.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: () => _sendMessage(_inputCtl.text),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),

            // In-sheet Side Menu Backdrop + Sliding Drawer
            if (_drawerOpen)
              Positioned.fill(
                child: GestureDetector(
                  key: const Key('manager.drawerBackdrop'),
                  onTap: () => setState(() => _drawerOpen = false),
                  child: Container(color: Colors.black.withValues(alpha: 0.45)),
                ),
              ),
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              top: 0,
              bottom: 0,
              left: _drawerOpen ? 0 : -320,
              width: (MediaQuery.of(context).size.width * 0.78).clamp(240.0, 310.0),
              child: Material(
                key: const Key('manager.sideMenu'),
                color: cs.surfaceContainerHigh,
                elevation: 8,
                shape: Border(right: BorderSide(color: cs.outlineVariant)),
                child: SafeArea(
                  top: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 16),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Manager Chats',
                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: cs.onSurface),
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: Icon(Icons.close_rounded, size: 19, color: cs.onSurfaceVariant),
                              onPressed: () => setState(() => _drawerOpen = false),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                        child: FilledButton.icon(
                          key: const Key('manager.sideMenu.newChat'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(40),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: _startNewChat,
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('New Chat', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                        ),
                      ),
                      Divider(height: 1, color: cs.outline),
                      Expanded(
                        child: _loadingConvs
                            ? const Center(child: CircularProgressIndicator())
                            : _convsError != null
                                ? ErrorView(error: _convsError!, compact: true, onRetry: _loadConversationsList)
                                : _convs.isEmpty
                                    ? Padding(
                                        padding: const EdgeInsets.all(20),
                                        child: Text(
                                          'No previous chats yet.',
                                          style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                                        ),
                                      )
                                    : ListView.separated(
                                        padding: const EdgeInsets.all(10),
                                        itemCount: _convs.length,
                                        separatorBuilder: (_, _) => const SizedBox(height: 4),
                                        itemBuilder: (_, i) {
                                          final conv = _convs[i];
                                          final id = '${conv['id'] ?? ''}';
                                          final title = '${conv['title'] ?? 'Trimqa Manager Chat'}';
                                          final active = id == _conversationId;
                                          final updatedAt = DateTime.tryParse('${conv['updatedAt'] ?? ''}');
                                          final count = (conv['_count'] is Map) ? (conv['_count']['messages'] as num?)?.toInt() : null;
                                          return Material(
                                            color: active ? AppTheme.primary.withValues(alpha: 0.14) : Colors.transparent,
                                            borderRadius: BorderRadius.circular(10),
                                            child: InkWell(
                                              borderRadius: BorderRadius.circular(10),
                                              onTap: () {
                                                setState(() => _drawerOpen = false);
                                                _loadConversation(id);
                                              },
                                              child: Padding(
                                                padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                                                child: Row(
                                                  children: [
                                                    Expanded(
                                                      child: Column(
                                                        crossAxisAlignment: CrossAxisAlignment.start,
                                                        children: [
                                                          Text(
                                                            title,
                                                            maxLines: 1,
                                                            overflow: TextOverflow.ellipsis,
                                                            style: TextStyle(
                                                              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                                                              fontSize: 13,
                                                              color: active ? AppTheme.primary : cs.onSurface,
                                                            ),
                                                          ),
                                                          const SizedBox(height: 2),
                                                          Text(
                                                            [
                                                              if (updatedAt != null) DateFormat.MMMd().format(updatedAt.toLocal()),
                                                              if (count != null) '$count msgs',
                                                            ].join(' · '),
                                                            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                    PopupMenuButton<String>(
                                                      padding: EdgeInsets.zero,
                                                      iconSize: 17,
                                                      onSelected: (v) => v == 'rename' ? _renameConv(conv) : _deleteConv(conv),
                                                      itemBuilder: (_) => [
                                                        const PopupMenuItem(value: 'rename', child: Text('Rename')),
                                                        PopupMenuItem(
                                                          value: 'delete',
                                                          child: Text('Delete', style: TextStyle(color: AppTheme.error)),
                                                        ),
                                                      ],
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessageBubble(ManagerChatMessage msg, ColorScheme cs) {
    if (msg.isUser) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Container(
              constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.primary,
                borderRadius: BorderRadius.circular(14).copyWith(bottomRight: Radius.zero),
              ),
              child: Text(
                msg.content,
                style: const TextStyle(fontSize: 13, color: Colors.white, height: 1.35),
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: AiBrandIcon(size: 26, borderRadius: 8),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(14).copyWith(topLeft: Radius.zero),
                    border: Border.all(color: cs.outline),
                  ),
                  child: _richText(
                    msg.content,
                    TextStyle(fontSize: 13, color: cs.onSurface, height: 1.42),
                  ),
                ),
              ),
            ],
          ),
          if (msg.suggestedActions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 34, top: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final act in msg.suggestedActions)
                    _CompactManagerActionButton(
                      action: act,
                      onTap: () => _handleAction(act),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _CompactManagerActionButton extends StatelessWidget {
  const _CompactManagerActionButton({required this.action, required this.onTap});
  final ManagerActionModel action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (Color tint, IconData icon) = switch (action.type) {
      'create_milestone' || 'update_milestone' => (AppTheme.success, Icons.flag_rounded),
      'open_posts' => (AppTheme.warning, Icons.schedule_send_rounded),
      'open_calendar' || 'update_calendar' => (AppTheme.primary, Icons.calendar_month_rounded),
      'open_studio' || 'analyze_video' => (AppTheme.accentBlue, Icons.auto_awesome_motion_rounded),
      'open_library' => (AppTheme.primary, Icons.folder_open_rounded),
      'open_engagement' || 'open_inbox_conversation' => (AppTheme.accent, Icons.bolt_rounded),
      'apply_director_rule' => (AppTheme.primary, Icons.tune_rounded),
      _ => (AppTheme.primary, Icons.arrow_forward_rounded),
    };

    return Material(
      color: tint.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: tint.withValues(alpha: 0.34)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 12.5, color: tint),
              const SizedBox(width: 5),
              Text(
                action.label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: tint,
                  height: 1.15,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
