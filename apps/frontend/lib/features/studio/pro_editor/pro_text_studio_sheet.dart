import 'package:flex_color_picker/flex_color_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/native_engine/edit_ir.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../custom_font_store.dart';
import '../font_picker_sheet.dart';
import '../studio_controller.dart';
import 'text_templates.dart';

String _motionLabel(String s) {
  if (s == 'none') return 'None';
  return s
      .split('_')
      .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');
}

/// Grounded Pro Text & Animated Templates Studio:
/// supports Text Templates, Font picker (Google + Custom fonts), Text Color,
/// Background Pill Color & opacity, In/Loop/Out Animations, Position, & Duration.
Future<void> showProTextStudioSheet(
  BuildContext context,
  StudioController c, {
  EditIrCaption? existingTitle,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF121214),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _ProTextStudioSheet(controller: c, existing: existingTitle),
  );
}

class _ProTextStudioSheet extends StatefulWidget {
  const _ProTextStudioSheet({required this.controller, this.existing});
  final StudioController controller;
  final EditIrCaption? existing;

  @override
  State<_ProTextStudioSheet> createState() => _ProTextStudioSheetState();
}

class _ProTextStudioSheetState extends State<_ProTextStudioSheet> {
  late final _textCtl = TextEditingController(text: widget.existing?.text ?? '');
  late final Map<String, dynamic> _baseStyle = Map<String, dynamic>.from(
    widget.existing?.style ?? TextTemplate.all.first.style(),
  );

  late String _fontFamily = (_baseStyle['fontFamily'] as String?) ?? 'Inter';
  late double _fontSize = ((_baseStyle['fontSizePx'] as num?)?.toDouble() ?? 72).clamp(24.0, 200.0);
  late String _textColor = (_baseStyle['textColor'] as String?) ?? '#FFFFFF';
  late String? _bgColor = (_baseStyle['background'] as Map?)?['color'] as String?;
  late bool _uppercase = _baseStyle['uppercase'] == true;
  late bool _shadow = _baseStyle['shadow'] != false;
  late int _strokeWidth = (_baseStyle['strokeWidthPx'] as num?)?.round() ?? 4;
  late double _posX = ((_baseStyle['positionX'] as num?)?.toDouble() ?? 0.5).clamp(0.15, 0.85);
  late double _posY = ((_baseStyle['positionY'] as num?)?.toDouble() ?? 0.25).clamp(0.1, 0.9);
  late double _durationSec = widget.existing == null
      ? 3.0
      : ((widget.existing!.endMs - widget.existing!.startMs) / 1000.0).clamp(0.5, 30.0);
  late String _enterType = (_baseStyle['enter'] as Map?)?['type']?.toString() ?? 'pop';
  late String _loopType = (_baseStyle['loop'] as Map?)?['type']?.toString() ?? 'none';
  late String _exitType = (_baseStyle['exit'] as Map?)?['type']?.toString() ?? 'fade';

  List<CustomFontEntry> _customFonts = const [];

  static const _textColors = ['#FFFFFF', '#EA580C', '#FFE600', '#22D3EE', '#4ADE80', '#F472B6', '#111111', '#EF4444'];
  static const _bgColors = <(String?, String)>[
    (null, 'None'),
    ('#121214EB', 'Obsidian'),
    ('#FFFFFFF2', 'White'),
    ('#EA580C', 'Orange'),
    ('#FFE600', 'Yellow'),
    ('#22D3EE4D', 'Glass'),
    ('#EF4444CC', 'Red'),
  ];
  static const _quickEnters = ['none', 'pop', 'slide_up', 'slide_down', 'fade', 'typewriter', 'zoom', 'bounce'];
  static const _quickLoops = ['none', 'pulse', 'float', 'wiggle', 'wave', 'bounce'];
  static const _quickExits = ['none', 'fade', 'slide_down', 'slide_up', 'zoom'];

  @override
  void initState() {
    super.initState();
    CustomFontStore.load().then((list) {
      if (mounted) setState(() => _customFonts = list);
    });
  }

  @override
  void dispose() {
    _textCtl.dispose();
    super.dispose();
  }

  static Color _hexColor(String hex) {
    var h = hex.replaceFirst('#', '').trim();
    if (h.length == 6) return Color(int.parse('FF$h', radix: 16));
    if (h.length == 8) return Color(int.parse('${h.substring(6, 8)}${h.substring(0, 6)}', radix: 16));
    return Colors.white;
  }

  static String _toHex6(Color c) {
    final r = (c.r * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();
    final g = (c.g * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();
    final b = (c.b * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();
    return '#$r$g$b';
  }

  void _applyTemplate(TextTemplate tpl) {
    final st = tpl.style();
    setState(() {
      if (_textCtl.text.trim().isEmpty) _textCtl.text = tpl.sample;
      _fontFamily = (st['fontFamily'] as String?) ?? 'Inter';
      _fontSize = ((st['fontSizePx'] as num?)?.toDouble() ?? 68).clamp(24.0, 200.0);
      _textColor = (st['textColor'] as String?) ?? '#FFFFFF';
      _bgColor = (st['background'] as Map?)?['color'] as String?;
      _uppercase = st['uppercase'] == true;
      _shadow = st['shadow'] != false;
      _strokeWidth = (st['strokeWidthPx'] as num?)?.round() ?? 0;
      _posX = ((st['positionX'] as num?)?.toDouble() ?? 0.5).clamp(0.15, 0.85);
      _posY = tpl.positionY;
      _durationSec = tpl.defaultSeconds.toDouble();
      _enterType = (st['enter'] as Map?)?['type']?.toString() ?? 'none';
      _loopType = (st['loop'] as Map?)?['type']?.toString() ?? 'none';
      _exitType = (st['exit'] as Map?)?['type']?.toString() ?? 'none';
    });
  }

  Future<void> _pickColorWheel(bool isBg) async {
    var chosen = _hexColor(isBg ? (_bgColor ?? '#EA580C') : _textColor);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF121214),
        title: Text(isBg ? 'Background Color' : 'Text Color', style: const TextStyle(color: Colors.white)),
        content: SingleChildScrollView(
          child: ColorPicker(
            color: chosen,
            pickersEnabled: const {ColorPickerType.wheel: true, ColorPickerType.accent: false, ColorPickerType.primary: false},
            enableOpacity: isBg,
            onColorChanged: (c) => chosen = c,
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              setState(() {
                if (isBg) {
                  _bgColor = '${_toHex6(chosen)}E6';
                } else {
                  _textColor = _toHex6(chosen);
                }
              });
              Navigator.pop(ctx);
            },
            child: const Text('Use'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickFont() async {
    final font = await showFontPickerSheet(
      context,
      selectedFont: _fontFamily,
      customFonts: _customFonts,
      onImportFont: () async {
        final e = await CustomFontStore.pickAndImport();
        if (e != null && mounted) {
          final loaded = await CustomFontStore.load();
          setState(() => _customFonts = loaded);
        }
        return e;
      },
    );
    if (font != null && mounted) setState(() => _fontFamily = font);
  }

  void _saveText() {
    final txt = _textCtl.text.trim();
    if (txt.isEmpty) {
      showError(context, 'Enter text before adding to timeline.');
      return;
    }
    final c = widget.controller;
    final totalMs = c.ir?.durationMs ?? 10000;
    final startMs = widget.existing?.startMs ?? c.playheadMs.clamp(0, totalMs - 400);
    final endMs = (startMs + (_durationSec * 1000).round()).clamp(startMs + 400, totalMs);
    final style = <String, dynamic>{
      ..._baseStyle,
      'fontFamily': _fontFamily,
      'fontSizePx': _fontSize.roundToDouble(),
      'textColor': _textColor,
      'highlightColor': _textColor,
      'strokeColor': '#000000',
      'strokeWidthPx': _strokeWidth,
      'shadow': _shadow,
      'uppercase': _uppercase,
      'positionX': _posX,
      'positionY': _posY,
      'background': _bgColor == null ? null : {'color': _bgColor, 'paddingPx': 18, 'radiusPx': 14},
      'enter': _enterType == 'none' ? null : {'type': _enterType, 'durationMs': _enterType == 'typewriter' ? 1100 : 360},
      'loop': _loopType == 'none' ? null : {'type': _loopType, 'periodMs': 1300},
      'exit': _exitType == 'none' ? null : {'type': _exitType, 'durationMs': 300},
    };

    final id = widget.existing?.id ?? 'title_${DateTime.now().millisecondsSinceEpoch}';
    final nextCap = EditIrCaption(
      id: id,
      kind: 'title',
      startMs: startMs,
      endMs: endMs,
      text: txt,
      style: style,
    );
    c.applyEdit((ir) {
      final list = [...ir.captions];
      final idx = list.indexWhere((e) => e.id == id);
      if (idx >= 0) {
        list[idx] = nextCap;
      } else {
        list.add(nextCap);
      }
      return ir.copyWith(captions: list);
    }, done: widget.existing == null ? 'Added animated text' : 'Updated text');

    Navigator.pop(context);
  }

  TextStyle _previewTextStyle() {
    if (!GoogleFonts.config.allowRuntimeFetching) {
      return TextStyle(fontFamily: _fontFamily);
    }
    try {
      return GoogleFonts.getFont(_fontFamily);
    } catch (_) {
      return TextStyle(fontFamily: _fontFamily);
    }
  }

  @override
  Widget build(BuildContext context) {
    final existingTitles = [
      for (final x in widget.controller.ir?.captions ?? const <EditIrCaption>[])
        if (x.kind == 'title') x,
    ];
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.84,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(width: 36, height: 4, decoration: BoxDecoration(color: const Color(0xFF3F3F46), borderRadius: BorderRadius.circular(4))),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Icon(Icons.title_rounded, color: AppTheme.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.existing == null ? 'Text & Animated Templates' : 'Edit Text Overlay',
                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (widget.existing != null)
                    IconButton(
                      icon: Icon(Icons.delete_outline_rounded, color: AppTheme.error),
                      onPressed: () {
                        widget.controller.applyEdit(
                          (ir) => ir.copyWith(captions: ir.captions.where((e) => e.id != widget.existing!.id).toList()),
                          done: 'Deleted text',
                        );
                        Navigator.pop(context);
                      },
                    ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Color(0xFFA1A1AA)),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFF27272A)),
            Expanded(
              child: ListView(
                key: const Key('proText.scroll'),
                padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.of(context).viewInsets.bottom + 20),
                children: [
                  // Live Styled Preview
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF09090B),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFF27272A)),
                    ),
                    child: Center(
                      child: Container(
                        padding: _bgColor != null ? const EdgeInsets.symmetric(horizontal: 14, vertical: 7) : EdgeInsets.zero,
                        decoration: _bgColor != null
                            ? BoxDecoration(color: _hexColor(_bgColor!), borderRadius: BorderRadius.circular(12))
                            : null,
                        child: Text(
                          (_uppercase ? _textCtl.text.toUpperCase() : _textCtl.text).trim().isEmpty
                              ? 'Text Preview'
                              : (_uppercase ? _textCtl.text.toUpperCase() : _textCtl.text),
                          textAlign: TextAlign.center,
                          style: _previewTextStyle().copyWith(
                            color: _hexColor(_textColor),
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            shadows: _shadow ? const [Shadow(blurRadius: 6, color: Colors.black87, offset: Offset(0, 2))] : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Existing titles quick edit
                  if (widget.existing == null && existingTitles.isNotEmpty) ...[
                    const Text('Active Text Layers (tap to delete)', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 11.5, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final t in existingTitles)
                          InputChip(
                            label: Text(t.text, maxLines: 1, overflow: TextOverflow.ellipsis),
                            onDeleted: () => setState(() {
                              widget.controller.applyEdit(
                                (ir) => ir.copyWith(captions: ir.captions.where((e) => e.id != t.id).toList()),
                                done: 'Removed text layer',
                              );
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Text input
                  TextField(
                    key: const Key('proText.input'),
                    controller: _textCtl,
                    maxLines: 2,
                    style: const TextStyle(color: Colors.white),
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: 'Type headline, lower-third or CTA…',
                      hintStyle: const TextStyle(color: Color(0xFF71717A)),
                      filled: true,
                      fillColor: const Color(0xFF18181B),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF27272A))),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Text Templates
                  const Text('Text Templates', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 76,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: TextTemplate.all.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, idx) {
                        final tpl = TextTemplate.all[idx];
                        return InkWell(
                          key: Key('proText.tpl.${tpl.id}'),
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _applyTemplate(tpl),
                          child: Container(
                            width: 124,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF18181B),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFF27272A)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(tpl.name, style: TextStyle(color: AppTheme.primary, fontSize: 11, fontWeight: FontWeight.w700)),
                                const SizedBox(height: 2),
                                Text(tpl.sample, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Font + Text Color + Bg Color
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: Color(0xFF27272A))),
                    tileColor: const Color(0xFF18181B),
                    leading: const Icon(Icons.font_download_rounded, color: Colors.white70),
                    title: const Text('Font', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                    subtitle: Text(_fontFamily, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14)),
                    trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white54),
                    onTap: _pickFont,
                  ),
                  const SizedBox(height: 12),

                  const Text('Text Color', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Custom color',
                          onPressed: () => _pickColorWheel(false),
                          icon: Icon(Icons.colorize_rounded, color: AppTheme.primary),
                        ),
                        for (final hex in _textColors)
                          GestureDetector(
                            onTap: () => setState(() => _textColor = hex),
                            child: Container(
                              width: 30,
                              height: 30,
                              margin: const EdgeInsets.only(right: 8),
                              decoration: BoxDecoration(
                                color: _hexColor(hex),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _textColor.toUpperCase() == hex ? AppTheme.primary : Colors.white24,
                                  width: _textColor.toUpperCase() == hex ? 3 : 1,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  const Text('Text Background', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Custom background',
                          onPressed: () => _pickColorWheel(true),
                          icon: Icon(Icons.colorize_rounded, color: AppTheme.primary),
                        ),
                        for (final (bgHex, bgLabel) in _bgColors)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(bgLabel),
                              selected: _bgColor == bgHex,
                              onSelected: (_) => setState(() => _bgColor = bgHex),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Animations (In / Loop / Out)
                  const Text('Enter Animation', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final a in _quickEnters)
                        ChoiceChip(
                          label: Text(_motionLabel(a)),
                          selected: _enterType == a,
                          onSelected: (_) => setState(() => _enterType = a),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text('Loop Motion & Exit', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final a in _quickLoops)
                        ChoiceChip(
                          label: Text(a == 'none' ? 'No loop' : _motionLabel(a)),
                          selected: _loopType == a,
                          onSelected: (_) => setState(() => _loopType = a),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text('Exit Animation', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final a in _quickExits)
                        ChoiceChip(
                          label: Text(_motionLabel(a)),
                          selected: _exitType == a,
                          onSelected: (_) => setState(() => _exitType = a),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Size, Stroke, Position & Duration sliders
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Size', style: TextStyle(color: Colors.white70, fontSize: 12.5)),
                      Text('${_fontSize.round()} px', style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(value: _fontSize, min: 24, max: 200, onChanged: (v) => setState(() => _fontSize = v)),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Outline Stroke', style: TextStyle(color: Colors.white70, fontSize: 12.5)),
                      Text('$_strokeWidth px', style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(
                    value: _strokeWidth.toDouble().clamp(0.0, 12.0),
                    min: 0,
                    max: 12,
                    divisions: 12,
                    onChanged: (v) => setState(() => _strokeWidth = v.round()),
                  ),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Duration', style: TextStyle(color: Colors.white70, fontSize: 12.5)),
                      Text('${_durationSec.toStringAsFixed(1)}s', style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(value: _durationSec, min: 0.5, max: 20, onChanged: (v) => setState(() => _durationSec = v)),

                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('Vertical:', style: TextStyle(color: Colors.white70, fontSize: 12.5)),
                      for (final (yVal, lbl) in const [(0.20, 'Top'), (0.50, 'Center'), (0.82, 'Bottom')])
                        ChoiceChip(
                          label: Text(lbl),
                          selected: (_posY - yVal).abs() < 0.08,
                          onSelected: (_) => setState(() => _posY = yVal),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('Align:', style: TextStyle(color: Colors.white70, fontSize: 12.5)),
                      for (final (xVal, lbl) in const [(0.20, 'Left'), (0.50, 'Center'), (0.80, 'Right')])
                        ChoiceChip(
                          label: Text(lbl),
                          selected: (_posX - xVal).abs() < 0.08,
                          onSelected: (_) => setState(() => _posX = xVal),
                        ),
                    ],
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Drop Shadow & Glow', style: TextStyle(color: Colors.white)),
                    value: _shadow,
                    onChanged: (v) => setState(() => _shadow = v),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Uppercase', style: TextStyle(color: Colors.white)),
                    value: _uppercase,
                    onChanged: (v) => setState(() => _uppercase = v),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const Key('proText.apply'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _saveText,
                  icon: const Icon(Icons.check_rounded),
                  label: Text(widget.existing == null ? 'Add Animated Text' : 'Update Text', style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
