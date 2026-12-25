import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/native_engine/edit_ir.dart';
import '../../core/providers.dart';
import '../../core/widgets/common.dart';
import 'caption_catalog.dart';
import 'caption_customize_sheet.dart';
import 'caption_gallery.dart';
import 'caption_motion_picker.dart';
import 'caption_presets_store.dart';
import 'caption_template_apply.dart';
import 'remote_caption_catalog_service.dart';
import 'safe_zone_guide.dart';
import 'studio_controller.dart';
import 'studio_feature_flags.dart';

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
    this.api,
    this.onRegenerate,
  });

  final StudioController controller;
  final void Function(MobileEditIr Function(MobileEditIr) op, {String? done}) onEdit;
  final Set<String>? captionIds;
  final List<String> brandColors;
  final bool animate;
  final ApiClient? api;
  final VoidCallback? onRegenerate;

  @override
  State<CaptionTemplatesPanel> createState() => _CaptionTemplatesPanelState();
}

class _CaptionTemplatesPanelState extends State<CaptionTemplatesPanel> {
  List<CustomCaptionPreset> _savedPresets = const [];
  List<CommunityCaptionPreset> _community = RemoteCaptionCatalogService.starterCommunity;
  int _tab = 0; // 0 = Built-in, 1 = My Presets, 2 = Community
  String _communitySort = 'popular';
  bool _syncingCommunity = false;

  @override
  void initState() {
    super.initState();
    _loadSavedPresets();
    _loadCommunity();
  }

  ApiClient? _resolveApi() {
    if (widget.api != null) return widget.api;
    try {
      return ProviderScope.containerOf(context, listen: false).read(apiClientProvider);
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadSavedPresets() async {
    final loaded = await CaptionPresetsStore.load();
    if (mounted) setState(() => _savedPresets = loaded);
  }

  Future<void> _loadCommunity() async {
    final cached = await RemoteCaptionCatalogService.loadCached();
    if (mounted) setState(() => _community = cached);
    if (!StudioFeatureFlags.communityTemplates) return;
    final api = _resolveApi();
    if (api == null) return;
    if (mounted) setState(() => _syncingCommunity = true);
    final synced = await RemoteCaptionCatalogService.sync(api, sort: _communitySort);
    if (mounted) {
      setState(() {
        _community = synced;
        _syncingCommunity = false;
      });
    }
  }

  Future<void> _shareToCommunity(CustomCaptionPreset p) async {
    final api = _resolveApi();
    if (api == null) {
      showError(context, 'Connect online to share presets to Community.');
      return;
    }
    final handle = await showDialog<String>(
      context: context,
      builder: (_) => const _PresetTextDialog(
        title: 'Share to Community',
        label: 'Your creator @handle',
        hint: '@yourhandle',
        initialText: '@',
        actionLabel: 'Publish',
      ),
    );
    if (handle == null || handle.trim().length < 2 || !mounted) return;
    try {
      final created = await RemoteCaptionCatalogService.publish(
        api,
        name: p.name,
        handle: handle.trim(),
        templateId: p.templateId,
        overrides: p.overrides,
      );
      if (!mounted) return;
      if (created == null) {
        showError(context, 'Could not publish preset. Please check your @handle.');
        return;
      }
      setState(() {
        _community = [created, ..._community.where((c) => c.id != created.id)];
        _tab = 2;
      });
      showSuccess(context, 'Published "${created.name}" to Community as ${created.handle}.');
    } catch (e) {
      if (mounted) showError(context, 'Could not publish preset: $e');
    }
  }

  List<CommunityCaptionPreset> get _sortedCommunity {
    final list = [..._community];
    if (_communitySort == 'new') {
      list.sort((a, b) => (b.isNew ? 1 : 0).compareTo(a.isNew ? 1 : 0));
    } else {
      list.sort((a, b) => b.likes.compareTo(a.likes));
    }
    return list;
  }

  void _applyCommunityPreset(CommunityCaptionPreset p) {
    setState(() => _selected = p.templateId);
    widget.controller.setSelectedCaptionTemplate(p.templateId);
    widget.controller.setPendingCaptionOverrides(p.overrides);
    if (_scope.isNotEmpty) {
      widget.onEdit(
        (ir) => CaptionTemplateApply.applyTemplate(
          ir,
          p.templateId,
          captionIds: widget.captionIds,
          overrides: p.overrides,
          languageCode: _language,
        ),
        done: 'Applied "${p.name}" by ${p.handle}',
      );
    }
  }

  List<EditIrCaption> get _scope => [
    for (final x in widget.controller.ir?.captions ?? const <EditIrCaption>[])
      if (x.kind == 'caption' && (widget.captionIds == null || widget.captionIds!.contains(x.id))) x,
  ];

  late String? _selected = () {
    final first = _scope.firstOrNull;
    final existing = first == null ? null : CaptionTemplateApply.templateOf(first.style)?.id;
    return existing ?? widget.controller.selectedCaptionTemplateId;
  }();

  CaptionOverrides get _currentOverrides {
    final first = _scope.firstOrNull;
    return _scope.isNotEmpty
        ? CaptionOverrides.fromJson(first?.style[CaptionTemplateApply.overridesKey])
        : widget.controller.pendingCaptionOverrides;
  }

  Future<void> _savePreset(CaptionTemplate t) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _PresetTextDialog(
        title: 'Save custom preset',
        label: 'Preset name',
        initialText: '${t.name} Custom',
        actionLabel: 'Save',
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final next = await CaptionPresetsStore.save(name: name, templateId: t.id, overrides: _currentOverrides);
    if (!mounted) return;
    setState(() => _savedPresets = next);
    showSuccess(context, 'Saved preset "$name".');
  }

  Future<void> _importPreset() async {
    final raw = await showDialog<String>(
      context: context,
      builder: (_) => const _PresetTextDialog(
        title: 'Import preset JSON',
        hint: 'Paste 180 preset JSON or CaptionCat schemaVersion: 1 JSON',
        actionLabel: 'Import',
        minLines: 4,
        maxLines: 8,
      ),
    );
    if (raw == null || raw.trim().isEmpty || !mounted) return;
    final parsed = CaptionPresetsStore.parseImportJson(raw);
    if (parsed == null || CaptionCatalog.byId(parsed.templateId) == null) {
      showError(context, 'Invalid preset JSON or unknown templateId.');
      return;
    }
    final next = await CaptionPresetsStore.save(name: parsed.name, templateId: parsed.templateId, overrides: parsed.overrides);
    if (!mounted) return;
    setState(() => _savedPresets = next);
    _applySavedPreset(parsed);
  }

  void _applySavedPreset(CustomCaptionPreset p) {
    setState(() => _selected = p.templateId);
    widget.controller.setSelectedCaptionTemplate(p.templateId);
    widget.controller.setPendingCaptionOverrides(p.overrides);
    if (_scope.isNotEmpty) {
      widget.onEdit(
        (ir) => CaptionTemplateApply.applyTemplate(
          ir,
          p.templateId,
          captionIds: widget.captionIds,
          overrides: p.overrides,
          languageCode: _language,
        ),
        done: 'Applied preset "${p.name}"',
      );
    }
  }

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
      (ir) => CaptionTemplateApply.applyTemplate(ir, t.id, captionIds: widget.captionIds, languageCode: _language),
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
      (ir) => CaptionTemplateApply.reset(ir, captionIds: widget.captionIds),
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
                            showSuccess(context, '${t.name} customized for when captions are generated.');
                            return;
                          }
                          widget.onEdit(
                            (ir) => CaptionTemplateApply.customize(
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

  Future<void> _openMotionPicker() async {
    final first = _scope.firstOrNull;
    final initial = CaptionMotionSelection.fromStyle(first?.style);
    await showCaptionMotionPickerSheet(
      context,
      initial: initial,
      animate: widget.animate,
      onApply: (sel) {
        final patch = sel.toStylePatch();
        widget.onEdit(
          (ir) => ir.copyWith(
            captions: [
              for (final x in ir.captions)
                if (x.kind == 'caption' && (widget.captionIds == null || widget.captionIds!.contains(x.id)))
                  EditIrCaption(
                    id: x.id,
                    kind: x.kind,
                    startMs: x.startMs,
                    endMs: x.endMs,
                    text: x.text,
                    words: x.words,
                    language: x.language,
                    style: {
                      ...x.style,
                      for (final e in patch.entries)
                        if (e.value != null) e.key: e.value,
                    }..removeWhere((k, _) => (k == 'enter' && patch['enter'] == null) || (k == 'loop' && patch['loop'] == null) || (k == 'exit' && patch['exit'] == null)),
                  )
                else
                  x,
            ],
          ),
          done: 'Updated In / Hold / Out motion',
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = _selected == null ? null : CaptionCatalog.byId(_selected!);
    final has = _scope.isNotEmpty;
    final cs = Theme.of(context).colorScheme;
    final showCommunity = StudioFeatureFlags.communityTemplates;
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
        SegmentedButton<int>(
          key: const ValueKey('templates-source-tabs'),
          segments: [
            ButtonSegment(value: 0, label: Text('Built-in (${CaptionCatalog.templates.length})')),
            ButtonSegment(value: 1, label: Text('My Presets (${_savedPresets.length})')),
            if (showCommunity) const ButtonSegment(value: 2, label: Text('Community')),
          ],
          selected: {_tab},
          onSelectionChanged: (s) => setState(() => _tab = s.first),
          showSelectedIcon: false,
        ),
        const SizedBox(height: 10),
        if (_tab == 0)
          CaptionGallery(
            controller: widget.controller,
            selectedId: _selected,
            onSelect: _apply,
            animate: widget.animate,
            searchTrailing: t == null
                ? null
                : OutlinedButton.icon(
                    key: const ValueKey('templates-save-preset'),
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10)),
                    onPressed: () => _savePreset(t),
                    icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                    label: const Text('Save'),
                  ),
          )
        else if (_tab == 1)
          _savedPresets.isEmpty
              ? Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      const Text('No saved presets yet', style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      Text('Customize any template and tap Save preset to reuse it across videos.',
                          textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ],
                  ),
                )
              : Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final p in _savedPresets)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: cs.outlineVariant),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            InkWell(
                              onTap: () => _applySavedPreset(p),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _PresetSwatch(templateId: p.templateId, overrides: p.overrides),
                                  const SizedBox(width: 8),
                                  Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 4),
                            if (showCommunity)
                              IconButton(
                                key: ValueKey('preset-share-${p.id}'),
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.all(4),
                                constraints: const BoxConstraints(),
                                tooltip: 'Share to Community',
                                icon: const Icon(Icons.public_rounded, size: 15),
                                onPressed: () => _shareToCommunity(p),
                              ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.all(4),
                              constraints: const BoxConstraints(),
                              tooltip: 'Copy preset JSON',
                              icon: const Icon(Icons.copy_rounded, size: 14),
                              onPressed: () async {
                                await Clipboard.setData(ClipboardData(text: CaptionPresetsStore.exportJson(p)));
                                if (context.mounted) showSuccess(context, 'Copied "${p.name}" JSON to clipboard.');
                              },
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.all(4),
                              constraints: const BoxConstraints(),
                              tooltip: 'Delete preset',
                              icon: const Icon(Icons.close_rounded, size: 14),
                              onPressed: () async {
                                final next = await CaptionPresetsStore.remove(p.id);
                                if (mounted) setState(() => _savedPresets = next);
                              },
                            ),
                          ],
                        ),
                      ),
                  ],
                )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  ChoiceChip(
                    key: const ValueKey('community-sort-popular'),
                    label: const Text('Popular'),
                    selected: _communitySort == 'popular',
                    onSelected: (_) {
                      setState(() => _communitySort = 'popular');
                      _loadCommunity();
                    },
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    key: const ValueKey('community-sort-new'),
                    label: const Text('New'),
                    selected: _communitySort == 'new',
                    onSelected: (_) {
                      setState(() => _communitySort = 'new');
                      _loadCommunity();
                    },
                  ),
                  const Spacer(),
                  if (_syncingCommunity)
                    const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                ],
              ),
              const SizedBox(height: 8),
              for (final p in _sortedCommunity)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    dense: true,
                    leading: _PresetSwatch(templateId: p.templateId, overrides: p.overrides),
                    title: Row(
                      children: [
                        Flexible(child: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700))),
                        if (p.isNew) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(color: Colors.green.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999)),
                            child: const Text('NEW', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Colors.green)),
                          ),
                        ],
                      ],
                    ),
                    subtitle: Text('${p.handle} · ${CaptionCatalog.byId(p.templateId)?.name ?? p.templateId} · ${p.likes} likes'),
                    trailing: FilledButton.tonal(
                      onPressed: () => _applyCommunityPreset(p),
                      child: const Text('Use'),
                    ),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton.tonalIcon(
              key: const ValueKey('templates-customize'),
              onPressed: t == null ? null : () => _customize(t),
              icon: const Icon(Icons.tune_rounded),
              label: const Text('Customize'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('templates-motion'),
              onPressed: has ? _openMotionPicker : null,
              icon: const Icon(Icons.animation_rounded, size: 18),
              label: const Text('In / Hold / Out'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('templates-import-preset'),
              onPressed: _importPreset,
              icon: const Icon(Icons.file_upload_outlined, size: 18),
              label: const Text('Import JSON'),
            ),
            TextButton.icon(
              key: const ValueKey('templates-reset'),
              onPressed: t == null ? null : _reset,
              icon: const Icon(Icons.restart_alt_rounded),
              label: const Text('Reset'),
            ),
            if (widget.onRegenerate != null)
              OutlinedButton.icon(
                key: const ValueKey('templates-regenerate'),
                onPressed: widget.onRegenerate,
                icon: const Icon(Icons.translate_rounded, size: 18),
                label: const Text('Regenerate'),
              ),
          ],
        ),
      ],
    );
  }
}

class _PresetTextDialog extends StatefulWidget {
  const _PresetTextDialog({
    required this.title,
    required this.actionLabel,
    this.label,
    this.hint,
    this.initialText = '',
    this.minLines = 1,
    this.maxLines = 1,
  });

  final String title;
  final String actionLabel;
  final String? label;
  final String? hint;
  final String initialText;
  final int minLines;
  final int maxLines;

  @override
  State<_PresetTextDialog> createState() => _PresetTextDialogState();
}

class _PresetTextDialogState extends State<_PresetTextDialog> {
  late final TextEditingController _ctl = TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _ctl,
        autofocus: true,
        minLines: widget.minLines,
        maxLines: widget.maxLines,
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hint,
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(context).pop(_ctl.text.trim()), child: Text(widget.actionLabel)),
      ],
    );
  }
}

/// Compact visual preview swatch for saved and community caption presets.
class _PresetSwatch extends StatelessWidget {
  const _PresetSwatch({required this.templateId, required this.overrides});
  final String templateId;
  final CaptionOverrides overrides;

  Color _parseHex(Object? raw, Color fallback) {
    if (raw is! String) return fallback;
    final clean = raw.trim().replaceFirst('#', '');
    if (clean.length == 6) {
      final v = int.tryParse('FF$clean', radix: 16);
      if (v != null) return Color(v);
    } else if (clean.length == 8) {
      final v = int.tryParse('${clean.substring(6, 8)}${clean.substring(0, 6)}', radix: 16);
      if (v != null) return Color(v);
    }
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    final tpl = CaptionCatalog.byId(templateId);
    final v2 = tpl?.styleV2;
    final paint = v2?['paint'] is Map ? v2!['paint'] as Map : const {};
    final fill = paint['fill'] is Map ? paint['fill'] as Map : const {};
    final bg = paint['background'] is Map ? paint['background'] as Map : const {};
    final words = v2?['words'] is Map ? v2!['words'] as Map : const {};
    final active = words['active'] is Map ? words['active'] as Map : const {};
    final activeBg = active['background'] is Map ? active['background'] as Map : const {};

    final textColor = _parseHex(overrides.colors['text'] ?? fill['color'] ?? fill['top'], Colors.white);
    final accentColor = _parseHex(
      overrides.colors['active'] ?? activeBg['color'] ?? active['color'],
      const Color(0xFF34D399),
    );
    final cardBg = bg['mode'] != null && bg['mode'] != 'none'
        ? _parseHex(overrides.colors['background'] ?? bg['color'], const Color(0xFF111827))
        : const Color(0xFF0F172A);

    return Container(
      width: 48,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: accentColor.withValues(alpha: 0.65), width: 1.2),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('A', style: TextStyle(color: textColor, fontWeight: FontWeight.w900, fontSize: 12, height: 1)),
          const SizedBox(width: 2),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
            decoration: BoxDecoration(
              color: activeBg['color'] != null ? accentColor : Colors.transparent,
              borderRadius: BorderRadius.circular(3),
            ),
            child: Text(
              'a',
              style: TextStyle(
                color: activeBg['color'] != null ? const Color(0xFF052E16) : accentColor,
                fontWeight: FontWeight.w900,
                fontSize: 11,
                height: 1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
