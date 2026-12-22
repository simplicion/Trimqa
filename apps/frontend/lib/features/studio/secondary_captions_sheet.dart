import 'package:flutter/material.dart';

import '../../core/content_languages.dart';
import '../../core/native_engine/edit_ir.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'studio_controller.dart';
import 'studio_telemetry.dart';

/// Identifies captions generated as a paired secondary dual-language subtitle lane.
bool isSecondaryCaption(EditIrCaption c) =>
    c.style['role'] == 'secondary_caption' || c.id.startsWith('cap2_');

/// Counts secondary dual-language caption cues currently on [ir].
int secondaryCaptionCount(MobileEditIr ir) =>
    ir.captions.where(isSecondaryCaption).length;

/// Removes all secondary dual-language caption cues while preserving primary captions and titles.
MobileEditIr removeSecondaryCaptions(MobileEditIr ir) => ir.copyWith(
  captions: [
    for (final c in ir.captions)
      if (!isSecondaryCaption(c)) c,
  ],
);

/// Adds or replaces a paired secondary dual-language caption lane synced to primary speech captions.
/// Uses `kind: 'text'` with `role: 'secondary_caption'` so both Flutter preview and Android Media3
/// render it natively with zero schema breakage and keep primary caption find/replace/re-template clean.
MobileEditIr applySecondaryCaptions(
  MobileEditIr ir,
  Map<String, String> translatedByPrimaryId, {
  required String targetLanguage,
  String script = 'native',
  bool placeAbove = false,
}) {
  final kept = [
    for (final c in ir.captions)
      if (!isSecondaryCaption(c)) c,
  ];
  final added = <EditIrCaption>[];
  for (final c in kept) {
    if (c.kind != 'caption') continue;
    final text = translatedByPrimaryId[c.id]?.trim() ?? '';
    if (text.isEmpty) continue;
    final primaryY = (c.style['positionY'] as num?)?.toDouble() ?? 0.72;
    final primaryX = (c.style['positionX'] as num?)?.toDouble() ?? 0.5;
    final primarySize = (c.style['fontSizePx'] as num?)?.toDouble() ?? 54.0;
    final secondaryY = (placeAbove ? primaryY - 0.09 : primaryY + 0.09).clamp(0.12, 0.90);
    final secondarySize = (primarySize * 0.68).clamp(22.0, 44.0);
    added.add(EditIrCaption(
      id: 'cap2_${c.id}',
      kind: 'text',
      startMs: c.startMs,
      endMs: c.endMs,
      text: text,
      words: const [],
      language: targetLanguage,
      style: {
        'preset': 'CLEAN',
        'animation': 'none',
        'fontFamily': 'Inter',
        'fontWeight': 700,
        'fontSizePx': secondarySize,
        'textColor': '#F8FAFC',
        'highlightColor': '#F8FAFC',
        'strokeColor': '#000000',
        'strokeWidthPx': 2.0,
        'shadow': true,
        'background': {'color': '#00000099', 'paddingPx': 10.0, 'radiusPx': 10.0},
        'uppercase': false,
        'positionX': primaryX,
        'positionY': secondaryY,
        'maxWidthFraction': 0.86,
        'role': 'secondary_caption',
        'targetLanguage': targetLanguage,
        'script': script,
      },
    ));
  }
  return ir.copyWith(captions: [...kept, ...added]);
}

Future<void> showSecondaryCaptionsSheet(
  BuildContext context, {
  required StudioController controller,
  required void Function(MobileEditIr Function(MobileEditIr) op, {String? done}) onEdit,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _SecondaryCaptionsSheet(controller: controller, onEdit: onEdit),
    );

class _SecondaryCaptionsSheet extends StatefulWidget {
  const _SecondaryCaptionsSheet({required this.controller, required this.onEdit});
  final StudioController controller;
  final void Function(MobileEditIr Function(MobileEditIr) op, {String? done}) onEdit;

  @override
  State<_SecondaryCaptionsSheet> createState() => _SecondaryCaptionsSheetState();
}

class _SecondaryCaptionsSheetState extends State<_SecondaryCaptionsSheet> {
  String _targetLang = 'en';
  bool _roman = false;
  bool _placeAbove = false;
  bool _busy = false;
  String? _error;

  static const _quickTargets = [
    ('en', 'English'),
    ('hi', 'Hindi'),
    ('te', 'Telugu'),
    ('ta', 'Tamil'),
    ('mr', 'Marathi'),
    ('bn', 'Bengali'),
    ('ar', 'Arabic'),
    ('es', 'Spanish'),
  ];

  String get _targetLabel => findContentLanguageOption(_targetLang)?.name ?? _targetLang;

  Future<void> _pickLanguage() async {
    final picked = await showContentLanguagePickerSheet(
      context,
      initial: ContentLanguageSpec(code: _targetLang),
      title: 'Secondary caption language',
    );
    if (picked != null && mounted) {
      setState(() => _targetLang = picked.code);
    }
  }

  Future<void> _generate() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final script = _roman ? 'roman' : 'native';
    try {
      final translated = await widget.controller.translateCaptions(_targetLang, script: script);
      if (!mounted) return;
      StudioTelemetry.record('secondary_captions.applied', {
        'targetLang': _targetLang,
        'script': script,
        'placeAbove': _placeAbove,
        'count': translated.length,
      });
      Navigator.of(context).pop();
      widget.onEdit(
        (ir) => applySecondaryCaptions(
          ir,
          translated,
          targetLanguage: _targetLang,
          script: script,
          placeAbove: _placeAbove,
        ),
        done: 'Added dual captions in $_targetLabel',
      );
    } catch (e) {
      StudioTelemetry.recordError('secondary_captions', e, null, {'targetLang': _targetLang});
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ir = widget.controller.ir;
    final existingCount = ir == null ? 0 : secondaryCaptionCount(ir);
    return Material(
      color: cs.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.of(context).viewInsets.bottom + 16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Dual-Language Captions', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(
                  'Adds a second synchronized subtitle track without changing your primary captions.',
                  style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text('Target language: ', style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
                    Text(_targetLabel, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                    const Spacer(),
                    TextButton.icon(
                      key: const Key('secondary.pickLanguage'),
                      onPressed: _pickLanguage,
                      icon: const Icon(Icons.language_rounded, size: 16),
                      label: const Text('All 60+'),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final q in _quickTargets)
                      ChoiceChip(
                        key: Key('secondary.lang.${q.$1}'),
                        label: Text(q.$2),
                        selected: _targetLang == q.$1,
                        onSelected: (_) => setState(() => _targetLang = q.$1),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Romanized letters (Hinglish / Tenglish style)', style: TextStyle(fontSize: 13.5)),
                  value: _roman,
                  onChanged: (v) => setState(() => _roman = v),
                ),
                const SizedBox(height: 6),
                SegmentedButton<bool>(
                  key: const Key('secondary.placement'),
                  segments: const [
                    ButtonSegment(value: false, label: Text('Below primary')),
                    ButtonSegment(value: true, label: Text('Above primary')),
                  ],
                  selected: {_placeAbove},
                  onSelectionChanged: (s) => setState(() => _placeAbove = s.first),
                  showSelectedIcon: false,
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
                ],
                const SizedBox(height: 14),
                FilledButton.icon(
                  key: const Key('secondary.generate'),
                  onPressed: _busy ? null : _generate,
                  icon: _busy
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.subtitles_outlined, size: 18),
                  label: Text(_busy ? 'Translating…' : (existingCount > 0 ? 'Update Dual Captions' : 'Add Dual Captions')),
                ),
                if (existingCount > 0) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const Key('secondary.remove'),
                    onPressed: _busy
                        ? null
                        : () {
                            Navigator.of(context).pop();
                            widget.onEdit(removeSecondaryCaptions, done: 'Removed secondary captions');
                          },
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: Text('Remove secondary captions ($existingCount)'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
