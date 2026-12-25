import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../content_languages.dart';
import '../providers.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// Compact translate & AI-edit icon trigger embeddable across generated content assets
/// (Shared Content scripts & carousels, Post Composer, Calendar pieces, Teleprompter, Trend Lab drafts).
/// Tapping opens a focused bottom sheet so screens stay clean and uncluttered.
class AiCommandEditBar extends ConsumerWidget {
  const AiCommandEditBar({
    super.key,
    required this.contentType, // video_script | carousel | text_post | caption | calendar_piece
    required this.getCurrentContent,
    required this.onTransformed,
    this.projectId,
    this.hintText = 'Ask AI: "Turn into Tenglish", "Sharper hook", "Shorten"...',
    this.onUndo,
    this.canUndo = false,
  });

  final String contentType;
  final Map<String, dynamic> Function() getCurrentContent;
  final void Function(Map<String, dynamic> updated, String summary) onTransformed;
  final String? projectId;
  final String hintText;
  final VoidCallback? onUndo;
  final bool canUndo;

  Future<void> _openSheet(BuildContext context, WidgetRef ref) async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => _AiCommandEditSheet(
        contentType: contentType,
        getCurrentContent: getCurrentContent,
        onTransformed: onTransformed,
        projectId: projectId,
        hintText: hintText,
        onUndo: onUndo,
        canUndo: canUndo,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: 'Translate or edit with AI',
          child: InkWell(
            key: const Key('aiEdit.trigger'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => _openSheet(context, ref),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: AppTheme.surfaceElevated,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.translate_rounded, size: 16, color: AppTheme.primary),
                  const SizedBox(width: 6),
                  const Text(
                    'Translate / Edit',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (canUndo && onUndo != null) ...[
          const SizedBox(width: 8),
          TextButton.icon(
            key: const Key('aiEdit.undo'),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            onPressed: onUndo,
            icon: const Icon(Icons.undo_rounded, size: 15),
            label: const Text('Undo', style: TextStyle(fontSize: 12)),
          ),
        ],
      ],
    );
  }
}

class _AiCommandEditSheet extends ConsumerStatefulWidget {
  const _AiCommandEditSheet({
    required this.contentType,
    required this.getCurrentContent,
    required this.onTransformed,
    required this.hintText,
    this.projectId,
    this.onUndo,
    this.canUndo = false,
  });

  final String contentType;
  final Map<String, dynamic> Function() getCurrentContent;
  final void Function(Map<String, dynamic> updated, String summary) onTransformed;
  final String? projectId;
  final String hintText;
  final VoidCallback? onUndo;
  final bool canUndo;

  @override
  ConsumerState<_AiCommandEditSheet> createState() => _AiCommandEditSheetState();
}

class _AiCommandEditSheetState extends ConsumerState<_AiCommandEditSheet> {
  final _ctl = TextEditingController();
  ContentLanguageSpec? _targetLang;
  bool _running = false;
  String? _error;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _submit([String? presetInstruction]) async {
    final instruction = (presetInstruction ?? _ctl.text).trim();
    if (instruction.isEmpty && _targetLang == null) return;
    final effective = instruction.isNotEmpty
        ? instruction
        : 'Convert this content naturally into ${_targetLang!.displayLabel} while keeping all core meaning intact.';

    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final res = await ref.read(apiClientProvider).post(
        '/api/v1/social-media/ai/transform',
        body: {
          if (widget.projectId != null && widget.projectId!.isNotEmpty) 'projectId': widget.projectId,
          'contentType': widget.contentType,
          'instruction': effective,
          if (_targetLang != null) 'targetLanguage': _targetLang!.toJson(),
          'currentContent': widget.getCurrentContent(),
        },
      );
      if (!mounted) return;
      final updated = res['updatedContent'];
      final summary = res['summary']?.toString() ?? 'Updated with AI.';
      if (updated is Map) {
        widget.onTransformed(Map<String, dynamic>.from(updated), summary);
        Navigator.of(context).pop();
        showGlobalSuccess(summary);
      } else {
        setState(() => _error = 'AI returned an empty rewrite. Try again.');
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppSheetGrabHandle(),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.translate_rounded, size: 19, color: AppTheme.primary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Translate or Edit with AI',
                  style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ActionChip(
                  key: const Key('aiEdit.langChip'),
                  avatar: Icon(Icons.translate_rounded, size: 14, color: AppTheme.primary),
                  label: Text(
                    _targetLang?.displayLabel ?? 'Choose Language…',
                    style: const TextStyle(fontSize: 12),
                  ),
                  onPressed: _running
                      ? null
                      : () async {
                          final picked = await showContentLanguagePickerSheet(
                            context,
                            title: 'Rewrite Into Language',
                            initial: _targetLang ?? ContentLanguageSpec.english,
                          );
                          if (picked != null && mounted) {
                            setState(() => _targetLang = picked);
                            await _submit('Rewrite naturally in ${picked.displayLabel}');
                          }
                        },
                ),
                const SizedBox(width: 6),
                for (final prompt in const [
                  ('Stronger hook', 'Rewrite the opening hook to be much sharper and higher retention'),
                  ('Shorter', 'Tighten and shorten this by ~30% without losing value'),
                  ('Conversational', 'Make this sound more natural, spoken, and conversational'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ActionChip(
                      label: Text(prompt.$1, style: const TextStyle(fontSize: 12)),
                      onPressed: _running ? null : () => _submit(prompt.$2),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('aiEdit.input'),
                  controller: _ctl,
                  enabled: !_running,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    hintText: widget.hintText,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  ),
                  style: const TextStyle(fontSize: 13.5),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                key: const Key('aiEdit.send'),
                onPressed: _running ? null : () => _submit(),
                icon: _running
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.arrow_upward_rounded, size: 20),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(fontSize: 12, color: AppTheme.error)),
          ],
        ],
      ),
    );
  }
}
