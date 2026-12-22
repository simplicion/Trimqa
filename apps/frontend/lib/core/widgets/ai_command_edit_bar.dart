import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../content_languages.dart';
import '../providers.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// Universal "Ask AI to Edit / Rewrite / Translate" bar embeddable on ANY generated content asset:
/// Calendar pieces, Shared Content scripts & carousels, Post Composer, Teleprompter, and Trend Lab drafts.
class AiCommandEditBar extends ConsumerStatefulWidget {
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

  @override
  ConsumerState<AiCommandEditBar> createState() => _AiCommandEditBarState();
}

class _AiCommandEditBarState extends ConsumerState<AiCommandEditBar> {
  final _ctl = TextEditingController();
  ContentLanguageSpec? _targetLang;
  bool _running = false;
  String? _lastSummary;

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
      _lastSummary = null;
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
        _ctl.clear();
        setState(() {
          _lastSummary = summary;
          _targetLang = null;
        });
        showSuccess(context, summary);
      } else {
        showError(context, 'AI returned an empty rewrite. Try again.');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.primary.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 15, color: AppTheme.primary),
              const SizedBox(width: 6),
              const Expanded(
                child: Text('Customize or Change Language with AI', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
              if (widget.canUndo && widget.onUndo != null)
                TextButton.icon(
                  key: const Key('aiEdit.undo'),
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  onPressed: _running ? null : widget.onUndo,
                  icon: const Icon(Icons.undo_rounded, size: 15),
                  label: const Text('Undo', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ActionChip(
                  key: const Key('aiEdit.langChip'),
                  avatar: Icon(Icons.translate_rounded, size: 14, color: AppTheme.primary),
                  label: Text(
                    _targetLang?.displayLabel ?? 'Language…',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  visualDensity: VisualDensity.compact,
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
                      label: Text(prompt.$1, style: const TextStyle(fontSize: 11.5)),
                      visualDensity: VisualDensity.compact,
                      onPressed: _running ? null : () => _submit(prompt.$2),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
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
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                key: const Key('aiEdit.send'),
                onPressed: _running ? null : () => _submit(),
                icon: _running
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.arrow_upward_rounded, size: 18),
              ),
            ],
          ),
          if (_lastSummary != null) ...[
            const SizedBox(height: 6),
            Text(_lastSummary!, style: TextStyle(fontSize: 11.5, color: AppTheme.success, fontWeight: FontWeight.w500)),
          ],
        ],
      ),
    );
  }
}
