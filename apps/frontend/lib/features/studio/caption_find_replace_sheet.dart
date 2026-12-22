import 'package:flutter/material.dart';

import '../../core/native_engine/edit_ir.dart';

/// Replaces [query] with [replacement] across every speech caption (and its word tokens)
/// while preserving exact millisecond timestamps and styles.
({MobileEditIr ir, int count}) replaceInCaptions(
  MobileEditIr ir, {
  required String query,
  required String replacement,
  bool caseSensitive = false,
}) {
  if (query.isEmpty) return (ir: ir, count: 0);
  final pattern = RegExp(RegExp.escape(query), caseSensitive: caseSensitive);
  var total = 0;
  final nextCaps = [
    for (final c in ir.captions)
      if (c.kind != 'caption')
        c
      else
        () {
          final textMatches = pattern.allMatches(c.text).length;
          if (textMatches == 0) return c;
          total += textMatches;
          final nextText = c.text.replaceAll(pattern, replacement);
          final nextWords = [
            for (final w in c.words)
              EditIrWord(
                text: w.text.replaceAll(pattern, replacement),
                startMs: w.startMs,
                endMs: w.endMs,
                highlight: w.highlight,
                color: w.color,
                scale: w.scale,
              ),
          ];
          return EditIrCaption(
            id: c.id,
            kind: c.kind,
            startMs: c.startMs,
            endMs: c.endMs,
            text: nextText,
            words: nextWords,
            style: c.style,
            language: c.language,
          );
        }(),
  ];
  if (total == 0) return (ir: ir, count: 0);
  return (ir: ir.copyWith(captions: nextCaps), count: total);
}

/// Global Find & Replace sheet for speech captions (preserves exact word timing).
class CaptionFindReplaceSheet extends StatefulWidget {
  const CaptionFindReplaceSheet({
    super.key,
    required this.ir,
    required this.onApply,
  });

  final MobileEditIr ir;
  final void Function(String query, String replacement, bool caseSensitive) onApply;

  @override
  State<CaptionFindReplaceSheet> createState() => _CaptionFindReplaceSheetState();
}

class _CaptionFindReplaceSheetState extends State<CaptionFindReplaceSheet> {
  final _findCtl = TextEditingController();
  final _replaceCtl = TextEditingController();
  bool _caseSensitive = false;

  int get _matchCount {
    final q = _findCtl.text;
    if (q.isEmpty) return 0;
    final re = RegExp(RegExp.escape(q), caseSensitive: _caseSensitive);
    var sum = 0;
    for (final c in widget.ir.captions) {
      if (c.kind == 'caption') sum += re.allMatches(c.text).length;
    }
    return sum;
  }

  @override
  void dispose() {
    _findCtl.dispose();
    _replaceCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final count = _matchCount;
    return Material(
      color: cs.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 14, 20, MediaQuery.of(context).viewInsets.bottom + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Find & Replace in Captions', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              TextField(
                key: const Key('findReplace.query'),
                controller: _findCtl,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Find word or phrase',
                  border: const OutlineInputBorder(),
                  suffixText: _findCtl.text.isEmpty ? null : '$count match${count == 1 ? '' : 'es'}',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('findReplace.replacement'),
                controller: _replaceCtl,
                decoration: const InputDecoration(
                  labelText: 'Replace with',
                  border: OutlineInputBorder(),
                ),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Case sensitive'),
                value: _caseSensitive,
                onChanged: (v) => setState(() => _caseSensitive = v == true),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const Key('findReplace.apply'),
                onPressed: count == 0
                    ? null
                    : () {
                        widget.onApply(_findCtl.text, _replaceCtl.text, _caseSensitive);
                        Navigator.of(context).pop();
                      },
                icon: const Icon(Icons.find_replace_rounded),
                label: Text('Replace All ($count)'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showCaptionFindReplaceSheet(
  BuildContext context, {
  required MobileEditIr ir,
  required void Function(String query, String replacement, bool caseSensitive) onApply,
}) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  builder: (_) => CaptionFindReplaceSheet(ir: ir, onApply: onApply),
);
