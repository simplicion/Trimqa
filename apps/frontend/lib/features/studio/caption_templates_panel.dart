import 'package:flutter/material.dart';

import '../../core/native_engine/edit_ir.dart';
import 'caption_catalog.dart';
import 'caption_customize_sheet.dart';
import 'caption_gallery.dart';
import 'caption_template_apply.dart';
import 'safe_zone_guide.dart';
import 'studio_controller.dart';
import 'timeline_ops.dart';

/// The template panel opened from the Captions tool: the live gallery (one tap applies a template to [captionIds],
/// all speech captions when null), then Customize (editable fields only) and Reset to template.
class CaptionTemplatesPanel extends StatefulWidget {
  const CaptionTemplatesPanel({
    super.key,
    required this.controller,
    required this.onEdit,
    this.captionIds,
    this.brandColors = const [],
    this.animate = true,
  });

  final StudioController controller;
  final void Function(MobileEditIr Function(MobileEditIr) op, {String? done}) onEdit;
  final Set<String>? captionIds;
  final List<String> brandColors;
  final bool animate;

  @override
  State<CaptionTemplatesPanel> createState() => _CaptionTemplatesPanelState();
}

class _CaptionTemplatesPanelState extends State<CaptionTemplatesPanel> {
  List<EditIrCaption> get _scope => [
    for (final x in widget.controller.ir?.captions ?? const <EditIrCaption>[])
      if (x.kind == 'caption' && (widget.captionIds == null || widget.captionIds!.contains(x.id))) x,
  ];

  late String? _selected = () {
    final first = _scope.firstOrNull;
    final existing = first == null ? null : CaptionTemplateApply.templateOf(first.style)?.id;
    return existing ?? widget.controller.selectedCaptionTemplateId;
  }();

  String get _scopeLabel {
    final ids = widget.captionIds;
    if (ids == null) return 'all captions';
    return '${ids.length} selected caption${ids.length == 1 ? '' : 's'}';
  }

  String? get _language {
    final c = widget.controller;
    final detected = c.transcript?.language;
    return detected != null && detected != 'und' ? detected : c.spokenLanguage;
  }

  void _apply(CaptionTemplate t) {
    setState(() => _selected = t.id);
    widget.controller.setSelectedCaptionTemplate(t.id);
    if (_scope.isEmpty) return;
    widget.onEdit(
      (ir) => TimelineOps.applyCaptionTemplate(ir, t.id, captionIds: widget.captionIds, languageCode: _language),
      done: '${t.name} applied to $_scopeLabel',
    );
  }

  void _reset() {
    widget.controller.setPendingCaptionOverrides(const CaptionOverrides());
    if (_scope.isEmpty) {
      setState(() {});
      return;
    }
    widget.onEdit(
      (ir) => TimelineOps.resetCaptionsToTemplate(ir, captionIds: widget.captionIds),
      done: 'Captions reset to the template',
    );
  }

  Future<void> _customize(CaptionTemplate t) async {
    final first = _scope.firstOrNull;
    final has = _scope.isNotEmpty;
    final initialOverrides = has
        ? CaptionOverrides.fromJson(first?.style[CaptionTemplateApply.overridesKey])
        : widget.controller.pendingCaptionOverrides;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.80,
        minChildSize: 0.45,
        maxChildSize: 0.96,
        builder: (sheetCtx, scrollController) {
          final cs = Theme.of(sheetCtx).colorScheme;
          return Material(
            color: cs.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(2)),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      controller: scrollController,
                      padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.of(sheetCtx).viewInsets.bottom + 16),
                      child: CaptionCustomizeSheet(
                        template: t,
                        initial: initialOverrides,
                        brandColors: widget.brandColors,
                        safeZone: SafeZonePlatform.fromName(first?.style['safeZone'] ?? 'tiktok'),
                        sampleText: first?.text ?? 'Your captions here',
                        scopeLabel: has ? _scopeLabel : 'new captions',
                        onApply: (o, zone) {
                          Navigator.of(sheetCtx).pop();
                          widget.controller.setPendingCaptionOverrides(o);
                          if (!has) {
                            widget.controller.setSelectedCaptionTemplate(t.id);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('${t.name} customized for when captions are generated.')),
                            );
                            return;
                          }
                          widget.onEdit(
                            (ir) => TimelineOps.customizeCaptions(
                              ir,
                              o,
                              captionIds: widget.captionIds,
                              safeZone: zone,
                              languageCode: _language,
                            ),
                            done: 'Customized $_scopeLabel',
                          );
                        },
                        onReset: () {
                          Navigator.of(sheetCtx).pop();
                          _reset();
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = _selected == null ? null : CaptionCatalog.byId(_selected!);
    final has = _scope.isNotEmpty;
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Caption templates', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        Text(
          has
              ? 'Tap a template to apply it to $_scopeLabel. Previews play the first 3 s of your clip.'
              : t != null
                  ? '${t.name} selected — will apply automatically when captions are generated.'
                  : 'Pick a template now or after generating captions.',
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 10),
        CaptionGallery(controller: widget.controller, selectedId: _selected, onSelect: _apply, animate: widget.animate),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          children: [
            FilledButton.tonalIcon(
              key: const ValueKey('templates-customize'),
              onPressed: t == null ? null : () => _customize(t),
              icon: const Icon(Icons.tune_rounded),
              label: const Text('Customize'),
            ),
            TextButton.icon(
              key: const ValueKey('templates-reset'),
              onPressed: t == null ? null : _reset,
              icon: const Icon(Icons.restart_alt_rounded),
              label: const Text('Reset to template'),
            ),
          ],
        ),
      ],
    );
  }
}
