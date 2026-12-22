import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'caption_catalog.dart';
import 'caption_fonts.dart';
import 'caption_template_apply.dart';
import 'custom_font_store.dart';
import 'safe_zone_guide.dart';

/// The Customize sheet: ONLY the fields the template lets a user change (CaptionTemplate.canEdit). Colours (brand
/// colours first), size within the template's range, position presets or a drag inside the safe zone, case, words
/// per line, motion intensity. Everything else is the template's signature and is not shown.
class CaptionCustomizeSheet extends StatefulWidget {
  const CaptionCustomizeSheet({
    super.key,
    required this.template,
    required this.initial,
    required this.onApply,
    required this.onReset,
    this.brandColors = const [],
    this.safeZone = SafeZonePlatform.tiktok,
    this.sampleText = 'Your captions here',
    this.scopeLabel = 'all captions',
  });

  final CaptionTemplate template;

  /// The overrides the captions have now (shown as the starting values).
  final CaptionOverrides initial;

  /// The changed overrides and the safe zone captions must stay inside.
  final void Function(CaptionOverrides overrides, SafeZonePlatform safeZone) onApply;
  final VoidCallback onReset;

  /// Brand kit colours (`#RRGGBB`), offered before the standard palette.
  final List<String> brandColors;
  final SafeZonePlatform safeZone;

  /// Used to size the block for the drag clamp.
  final String sampleText;
  final String scopeLabel;

  @override
  State<CaptionCustomizeSheet> createState() => _CaptionCustomizeSheetState();
}

class _CaptionCustomizeSheetState extends State<CaptionCustomizeSheet> {
  late CaptionOverrides o = widget.initial;
  late SafeZonePlatform zone = widget.safeZone;
  List<CustomFontEntry> _customFonts = const [];
  String? _selectedFont;
  int? _fontWeight;
  double? _letterSpacingEm;
  double? _lineHeight;
  double? _strokeWidthPx;
  double? _bgOpacity;
  String _align = 'center';
  bool _underline = false;

  static const _weightOptions = <(int, String)>[
    (300, 'Light (300)'),
    (400, 'Regular (400)'),
    (500, 'Medium (500)'),
    (600, 'SemiBold (600)'),
    (700, 'Bold (700)'),
    (800, 'ExtraBold (800)'),
    (900, 'Black (900)'),
  ];

  @override
  void initState() {
    super.initState();
    final v2Typo = widget.template.styleV2['typography'];
    final v2Layout = widget.template.styleV2['layout'];
    _selectedFont = widget.initial.fontFamily ?? (v2Typo is Map && v2Typo['fonts'] is Map ? (v2Typo['fonts'] as Map)['latin'] as String? : null) ?? legacy['fontFamily'] as String? ?? 'Inter';
    _fontWeight = widget.initial.fontWeight;
    _letterSpacingEm = widget.initial.letterSpacingEm;
    _lineHeight = widget.initial.lineHeight;
    _strokeWidthPx = widget.initial.strokeWidthPx;
    _bgOpacity = widget.initial.bgOpacity;
    _align = widget.initial.align ?? (v2Layout is Map ? v2Layout['align'] as String? : null) ?? 'center';
    _underline = widget.initial.underline ?? false;
    CustomFontStore.load().then((list) {
      if (mounted) setState(() => _customFonts = list);
    });
  }

  Widget _resetRowIcon(String tooltip, VoidCallback onTap) => IconButton(
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
    tooltip: tooltip,
    icon: const Icon(Icons.restart_alt_rounded, size: 16),
    onPressed: onTap,
  );

  int get _defaultWeight {
    final v2Typo = t.styleV2['typography'];
    return ((v2Typo is Map ? v2Typo['weight'] : null) ?? legacy['fontWeight'] ?? 800) is num
        ? (((v2Typo is Map ? v2Typo['weight'] : null) ?? legacy['fontWeight'] ?? 800) as num).toInt()
        : 800;
  }

  double get _defaultLetterSpacing {
    final v2Typo = t.styleV2['typography'];
    return v2Typo is Map && v2Typo['letterSpacingEm'] is num ? (v2Typo['letterSpacingEm'] as num).toDouble() : 0.0;
  }

  double get _defaultLineHeight {
    final v2Typo = t.styleV2['typography'];
    return v2Typo is Map && v2Typo['lineHeight'] is num ? (v2Typo['lineHeight'] as num).toDouble() : 1.15;
  }

  double get _defaultStrokeWidth {
    final paint = t.styleV2['paint'];
    final strokes = paint is Map ? paint['strokes'] : null;
    if (strokes is List && strokes.isNotEmpty && strokes.first is Map && strokes.first['widthPx'] is num) {
      return (strokes.first['widthPx'] as num).toDouble();
    }
    return (legacy['strokeWidthPx'] as num?)?.toDouble() ?? 0.0;
  }

  double get _defaultBgOpacity {
    final paint = t.styleV2['paint'];
    final bg = paint is Map ? paint['background'] : null;
    if (bg is Map && bg['opacity'] is num) return (bg['opacity'] as num).toDouble();
    return 1.0;
  }

  Widget _livePreview() {
    final textHex = o.colors['text'] ?? _templateColor('text') ?? '#FFFFFF';
    final activeHex = o.colors['active'] ?? _templateColor('active') ?? '#34D399';
    final bgHex = o.colors['background'] ?? _templateColor('background');
    final w = (_fontWeight ?? _defaultWeight).clamp(100, 900);
    final weight = FontWeight.values[(w / 100).round() - 1];
    final textCase = o.textCase ?? (legacy['uppercase'] == true ? 'upper' : 'none');
    final raw = widget.sampleText.trim().isEmpty ? 'Your captions here' : widget.sampleText.trim();
    final display = textCase == 'upper' ? raw.toUpperCase() : raw;
    final words = display.split(RegExp(r'\s+')).where((e) => e.isNotEmpty).take(4).toList();
    final tracking = (_letterSpacingEm ?? _defaultLetterSpacing) * 18.0;
    final height = (_lineHeight ?? _defaultLineHeight).clamp(0.85, 1.8);
    final bgOp = (_bgOpacity ?? _defaultBgOpacity).clamp(0.0, 1.0);
    final align = switch (_align) {
      'start' => WrapAlignment.start,
      'end' => WrapAlignment.end,
      _ => WrapAlignment.center,
    };
    return Container(
      key: const ValueKey('customize-live-preview'),
      margin: const EdgeInsets.only(top: 10, bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: const Color(0xFF0E1015),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      alignment: switch (_align) {
        'start' => Alignment.centerLeft,
        'end' => Alignment.centerRight,
        _ => Alignment.center,
      },
      child: Container(
        padding: bgHex != null ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6) : EdgeInsets.zero,
        decoration: bgHex != null
            ? BoxDecoration(
                color: _color(bgHex).withValues(alpha: bgOp),
                borderRadius: BorderRadius.circular(10),
                border: bgOp < 0.78 ? Border.all(color: Colors.white.withValues(alpha: 0.25)) : null,
              )
            : null,
        child: Wrap(
          alignment: align,
          spacing: 5,
          runSpacing: 2,
          children: [
            for (var i = 0; i < words.length; i++)
              Text(
                words[i],
                style: TextStyle(
                  fontFamily: _selectedFont ?? 'Inter',
                  fontWeight: weight,
                  fontSize: 18,
                  letterSpacing: tracking,
                  height: height,
                  decoration: _underline ? TextDecoration.underline : TextDecoration.none,
                  color: i == words.length - 1 ? _color(activeHex) : _color(textHex),
                  shadows: const [Shadow(offset: Offset(0, 1.5), blurRadius: 4, color: Colors.black87)],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _importFont() async {
    try {
      final entry = await CustomFontStore.pickAndImport();
      if (entry == null || !mounted) return;
      final list = await CustomFontStore.load();
      if (!mounted) return;
      setState(() {
        _customFonts = list;
        _selectedFont = entry.family;
      });
      showSuccess(context, 'Imported font "${entry.family}".');
    } catch (e) {
      if (mounted) showError(context, 'Font import failed: $e');
    }
  }

  static const palette = ['#FFFFFF', '#000000', '#FFE600', '#FACC15', '#22C55E', '#22D3EE', '#3B82F6', '#F472B6', '#EF4444', '#A855F7'];

  CaptionTemplate get t => widget.template;
  Map<String, dynamic> get legacy => CaptionTemplateApply.baseStyle(t);

  double get _templateSize => ((legacy['fontSizePx'] as num?)?.toDouble() ?? 64).clamp(t.sizeRangePx.min, t.sizeRangePx.max);

  void _set(CaptionOverrides changes) => setState(() => o = o.merge(changes));

  /// The colour roles this template draws.
  List<(String, String)> get _roles => [
    ('text', 'Text'),
    ('active', 'Spoken word'),
    if (((legacy['strokeWidthPx'] as num?) ?? 0) > 0) ('stroke', 'Outline'),
    if (legacy['background'] is Map) ('background', 'Background'),
    ('emphasis', 'Key word'),
  ];

  String? _templateColor(String role) => switch (role) {
    'text' => legacy['textColor'] as String?,
    'active' => legacy['highlightColor'] as String?,
    'stroke' => legacy['strokeColor'] as String?,
    'background' => (legacy['background'] as Map?)?['color'] as String?,
    _ => null,
  };

  static Color _color(String hex) {
    final h = hex.replaceFirst('#', '');
    return Color(int.parse(h.length == 8 ? h.substring(6) + h.substring(0, 6) : 'FF$h', radix: 16));
  }

  late final TextEditingController _sizeCtl = TextEditingController(
    text: (o.sizePx ?? _templateSize).clamp(t.sizeRangePx.min, t.sizeRangePx.max).round().toString(),
  );

  @override
  void dispose() {
    _sizeCtl.dispose();
    super.dispose();
  }

  static String _toHex(Color c) {
    final r = (c.r * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();
    final g = (c.g * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();
    final b = (c.b * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();
    return '#$r$g$b';
  }

  Future<void> _pickCustomColor(String role, String roleName) async {
    final currentHex = o.colors[role] ?? _templateColor(role) ?? '#FFFFFF';
    final picked = await showDialog<String>(
      context: context,
      builder: (_) => _CustomColorDialog(
        roleName: roleName,
        initialColor: _color(currentHex),
      ),
    );
    if (picked != null && mounted) {
      _set(CaptionOverrides(colors: {role: picked}));
    }
  }

  Widget _label(String s) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 4),
    child: Text(s, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Theme.of(context).colorScheme.onSurfaceVariant)),
  );

  Widget _swatch(String role, String hex, {bool brand = false}) {
    final current = (o.colors[role] ?? _templateColor(role))?.toUpperCase();
    final on = current != null && current.startsWith(hex.toUpperCase());
    return Semantics(
      button: true,
      selected: on,
      label: '${brand ? 'Brand colour' : 'Colour'} $hex',
      child: GestureDetector(
        key: ValueKey('swatch-$role-$hex'),
        onTap: () => _set(CaptionOverrides(colors: {role: hex})),
        child: Container(
          width: 30,
          height: 30,
          margin: const EdgeInsets.only(right: 6),
          decoration: BoxDecoration(
            color: _color(hex),
            shape: brand ? BoxShape.rectangle : BoxShape.circle,
            borderRadius: brand ? BorderRadius.circular(6) : null,
            border: Border.all(color: on ? AppTheme.primary : Theme.of(context).colorScheme.outline, width: on ? 3 : 1),
          ),
        ),
      ),
    );
  }

  Widget _colors() => Column(
    key: const ValueKey('customize-colors'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final (role, name) in _roles) ...[
        _label(name),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Tooltip(
                message: 'Custom $name color (HSV / HEX)',
                child: InkWell(
                  key: ValueKey('custom-color-btn-$role'),
                  borderRadius: BorderRadius.circular(15),
                  onTap: () => _pickCustomColor(role, name),
                  child: Container(
                    width: 30,
                    height: 30,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const SweepGradient(
                        colors: [Colors.red, Colors.yellow, Colors.green, Colors.cyan, Colors.blue, Colors.purple, Colors.red],
                      ),
                      border: Border.all(color: Theme.of(context).colorScheme.outline),
                    ),
                    child: const Icon(Icons.colorize_rounded, size: 15, color: Colors.white),
                  ),
                ),
              ),
              for (final b in widget.brandColors) _swatch(role, b, brand: true),
              if (widget.brandColors.isNotEmpty) const SizedBox(width: 8),
              for (final p in palette) _swatch(role, p),
            ],
          ),
        ),
      ],
    ],
  );

  Widget _size() {
    final r = t.sizeRangePx;
    final v = (o.sizePx ?? _templateSize).clamp(r.min, r.max);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: _label('Size (${r.min.round()}–${r.max.round()} px)')),
            SizedBox(
              width: 78,
              child: TextField(
                key: const ValueKey('customize-size-input'),
                controller: _sizeCtl,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                decoration: const InputDecoration(
                  isDense: true,
                  suffixText: 'px',
                  contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (raw) {
                  final parsed = double.tryParse(raw.trim());
                  if (parsed != null) {
                    final clamped = parsed.clamp(r.min, r.max).toDouble();
                    _sizeCtl.text = clamped.round().toString();
                    _set(CaptionOverrides(sizePx: clamped));
                  } else {
                    _sizeCtl.text = v.round().toString();
                  }
                },
              ),
            ),
          ],
        ),
        Slider(
          key: const ValueKey('customize-size'),
          value: v,
          min: r.min,
          max: r.max,
          onChanged: (x) {
            _sizeCtl.text = x.round().toString();
            _set(CaptionOverrides(sizePx: x));
          },
        ),
      ],
    );
  }

  Widget _position() {
    final preset = o.position ?? (t.styleV2['layout'] is Map ? (t.styleV2['layout'] as Map)['position'] as String? : null) ?? 'lower-third';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label('Position'),
        SegmentedButton<String>(
          key: const ValueKey('customize-position'),
          segments: const [
            ButtonSegment(value: 'upper-third', label: Text('Top')),
            ButtonSegment(value: 'center', label: Text('Middle')),
            ButtonSegment(value: 'lower-third', label: Text('Bottom')),
          ],
          emptySelectionAllowed: true,
          selected: {if (preset != 'custom') preset},
          onSelectionChanged: (s) => s.isEmpty ? null : _set(CaptionOverrides(position: s.first)),
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CaptionDragPad(
              key: const ValueKey('caption-drag-pad'),
              zone: zone,
              x: o.position == 'custom' ? (o.x ?? 0.5) : 0.5,
              y: o.position == 'custom' ? (o.y ?? 0.68) : CaptionOverrides.presetY[preset] ?? 0.68,
              block: CaptionTemplateApply.blockSize(widget.sampleText, o.sizePx ?? _templateSize),
              onChanged: (p) => _set(CaptionOverrides(position: 'custom', x: p.dx, y: p.dy)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Drag to place. Captions stay inside the safe zone of:', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final z in SafeZonePlatform.values)
                        ChoiceChip(
                          label: Text(z.label),
                          selected: zone == z,
                          onSelected: (_) => setState(() => zone = z),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _words() {
    final g = t.styleV2['grouping'];
    final v = o.maxWords ?? (g is Map ? (g['maxWords'] as num?)?.toInt() : null) ?? 3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label('Words per line: ${v.clamp(1, 6)}'),
        Slider(
          key: const ValueKey('customize-words'),
          value: v.clamp(1, 6).toDouble(),
          min: 1,
          max: 6,
          divisions: 5,
          onChanged: (x) => _set(CaptionOverrides(maxWords: x.round())),
        ),
      ],
    );
  }

  Widget _motion() {
    final m = t.styleV2['motion'];
    final v = o.motionIntensity ?? (m is Map ? (m['intensity'] as num?)?.toDouble() : null) ?? 1.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label('Motion: ${(v * 100).round()} %'),
        Slider(
          key: const ValueKey('customize-motion'),
          value: v.clamp(0.0, 1.0),
          onChanged: (x) => _set(CaptionOverrides(motionIntensity: x)),
        ),
      ],
    );
  }

  Widget _fontsSection() {
    final families = [
      ..._customFonts.map((f) => f.family),
      ...CaptionFonts.licences.keys,
    ].toSet().toList()
      ..sort();
    final effectiveWeight = _fontWeight ?? _defaultWeight;
    final snappedWeight = _weightOptions.map((e) => e.$1).reduce((a, b) => (a - effectiveWeight).abs() <= (b - effectiveWeight).abs() ? a : b);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                key: const ValueKey('customize-font-family'),
                initialValue: families.contains(_selectedFont) ? _selectedFont : 'Inter',
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Font Family',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final f in families) DropdownMenuItem(value: f, child: Text(f, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _selectedFont = v);
                },
              ),
            ),
            const SizedBox(width: 4),
            _resetRowIcon('Reset font family', () {
              final v2Typo = t.styleV2['typography'];
              setState(() => _selectedFont = (v2Typo is Map && v2Typo['fonts'] is Map ? (v2Typo['fonts'] as Map)['latin'] as String? : null) ?? legacy['fontFamily'] as String? ?? 'Inter');
            }),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<int>(
                key: const ValueKey('customize-font-weight'),
                initialValue: snappedWeight,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Font Face / Weight',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final (w, lbl) in _weightOptions) DropdownMenuItem(value: w, child: Text(lbl)),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _fontWeight = v);
                },
              ),
            ),
            const SizedBox(width: 4),
            _resetRowIcon('Reset font weight', () => setState(() => _fontWeight = null)),
          ],
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('customize-upload-font'),
          onPressed: _importFont,
          icon: const Icon(Icons.font_download_outlined, size: 16),
          label: Text(_customFonts.isEmpty ? 'Upload custom font (.ttf/.otf)' : 'Upload font (${_customFonts.length} custom)'),
        ),
      ],
    );
  }

  Widget _formatSection() {
    final v2Typo = t.styleV2['typography'];
    final current = o.textCase ?? (v2Typo is Map ? v2Typo['case'] as String? : null) ?? (legacy['uppercase'] == true ? 'upper' : 'none');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (t.canEdit('sizePx')) _size(),
        if (t.canEdit('case')) ...[
          Row(
            children: [
              Expanded(child: _label('Styles (Tt / T / t / U)')),
              _resetRowIcon('Reset case & underline', () {
                setState(() {
                  o = CaptionOverrides(
                    colors: o.colors,
                    sizePx: o.sizePx,
                    position: o.position,
                    x: o.x,
                    y: o.y,
                    maxWords: o.maxWords,
                    motionIntensity: o.motionIntensity,
                    fontFamily: _selectedFont,
                    fontWeight: _fontWeight,
                    letterSpacingEm: _letterSpacingEm,
                    lineHeight: _lineHeight,
                    strokeWidthPx: _strokeWidthPx,
                    bgOpacity: _bgOpacity,
                    align: _align,
                    underline: false,
                  );
                  _underline = false;
                });
              }),
            ],
          ),
          Wrap(
            key: const ValueKey('customize-case'),
            spacing: 8,
            runSpacing: 6,
            children: [
              ChoiceChip(label: const Text('Tt'), selected: current == 'title', onSelected: (_) => _set(const CaptionOverrides(textCase: 'title'))),
              ChoiceChip(label: const Text('T'), selected: current == 'upper', onSelected: (_) => _set(const CaptionOverrides(textCase: 'upper'))),
              ChoiceChip(label: const Text('t'), selected: current == 'none', onSelected: (_) => _set(const CaptionOverrides(textCase: 'none'))),
              FilterChip(
                key: const ValueKey('customize-underline'),
                label: const Text('U', style: TextStyle(decoration: TextDecoration.underline)),
                selected: _underline,
                onSelected: (v) => setState(() => _underline = v),
              ),
            ],
          ),
        ],
        if (t.canEdit('maxWords')) _words(),
        Row(
          children: [
            Expanded(child: _label('Letter Spacing: ${((_letterSpacingEm ?? _defaultLetterSpacing) * 100).round()}%')),
            _resetRowIcon('Reset tracking', () => setState(() => _letterSpacingEm = null)),
          ],
        ),
        Slider(
          key: const ValueKey('customize-letter-spacing'),
          value: (_letterSpacingEm ?? _defaultLetterSpacing).clamp(-0.06, 0.25),
          min: -0.06,
          max: 0.25,
          onChanged: (v) => setState(() => _letterSpacingEm = v),
        ),
        Row(
          children: [
            Expanded(child: _label('Line Height: ${(_lineHeight ?? _defaultLineHeight).toStringAsFixed(2)}×')),
            _resetRowIcon('Reset line height', () => setState(() => _lineHeight = null)),
          ],
        ),
        Slider(
          key: const ValueKey('customize-line-height'),
          value: (_lineHeight ?? _defaultLineHeight).clamp(0.90, 1.65),
          min: 0.90,
          max: 1.65,
          onChanged: (v) => setState(() => _lineHeight = v),
        ),
        Row(
          children: [
            Expanded(child: _label('Outline Width: ${(_strokeWidthPx ?? _defaultStrokeWidth).toStringAsFixed(1)} px')),
            _resetRowIcon('Reset outline width', () => setState(() => _strokeWidthPx = null)),
          ],
        ),
        Slider(
          key: const ValueKey('customize-stroke-width'),
          value: (_strokeWidthPx ?? _defaultStrokeWidth).clamp(0.0, 12.0),
          min: 0.0,
          max: 12.0,
          onChanged: (v) => setState(() => _strokeWidthPx = v),
        ),
        if (legacy['background'] is Map || (t.styleV2['paint'] is Map && (t.styleV2['paint'] as Map)['background'] is Map)) ...[
          Row(
            children: [
              Expanded(child: _label('Pill Opacity: ${((_bgOpacity ?? _defaultBgOpacity) * 100).round()}%')),
              _resetRowIcon('Reset pill opacity', () => setState(() => _bgOpacity = null)),
            ],
          ),
          Slider(
            key: const ValueKey('customize-bg-opacity'),
            value: (_bgOpacity ?? _defaultBgOpacity).clamp(0.0, 1.0),
            min: 0.0,
            max: 1.0,
            onChanged: (v) => setState(() => _bgOpacity = v),
          ),
        ],
      ],
    );
  }

  Widget _alignSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _label('Text Alignment'),
      SegmentedButton<String>(
        key: const ValueKey('customize-align'),
        segments: const [
          ButtonSegment(value: 'start', icon: Icon(Icons.format_align_left_rounded, size: 16)),
          ButtonSegment(value: 'center', icon: Icon(Icons.format_align_center_rounded, size: 16)),
          ButtonSegment(value: 'end', icon: Icon(Icons.format_align_right_rounded, size: 16)),
        ],
        selected: {_align},
        onSelectionChanged: (s) => setState(() => _align = s.first),
        showSelectedIcon: false,
      ),
      const SizedBox(height: 8),
      _label('Safe Zone Overlay'),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final z in SafeZonePlatform.values)
            ChoiceChip(
              label: Text(z.label),
              selected: zone == z,
              onSelected: (_) => setState(() => zone = z),
            ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final nothing = !captionEditableFields.any(t.canEdit);
    final posX = o.position == 'custom' ? (o.x ?? 0.5) : 0.5;
    final posY = o.position == 'custom'
        ? (o.y ?? 0.68)
        : CaptionOverrides.presetY[o.position ?? 'lower-third'] ?? 0.68;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Customize ${t.name}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          Text(
            'Changes ${widget.scopeLabel} across Fonts, Format, Alignment, Position, and Color.',
            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          _livePreview(),
          const SizedBox(height: 4),
          if (nothing)
            const Padding(padding: EdgeInsets.only(top: 12), child: Text('This template has no adjustable settings.')),
          ExpansionTile(
            key: const ValueKey('customize-sec-fonts'),
            tilePadding: EdgeInsets.zero,
            title: const Text('Fonts', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            initiallyExpanded: true,
            children: [Padding(padding: const EdgeInsets.only(bottom: 10), child: _fontsSection())],
          ),
          if (t.canEdit('sizePx') || t.canEdit('case') || t.canEdit('maxWords'))
            ExpansionTile(
              key: const ValueKey('customize-sec-format'),
              tilePadding: EdgeInsets.zero,
              title: const Text('Format', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              initiallyExpanded: true,
              children: [Padding(padding: const EdgeInsets.only(bottom: 10), child: _formatSection())],
            ),
          ExpansionTile(
            key: const ValueKey('customize-sec-align'),
            tilePadding: EdgeInsets.zero,
            title: const Text('Alignment & Safe Zone', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            initiallyExpanded: false,
            children: [Padding(padding: const EdgeInsets.only(bottom: 10), child: _alignSection())],
          ),
          if (t.canEdit('position'))
            ExpansionTile(
              key: const ValueKey('customize-sec-position'),
              tilePadding: EdgeInsets.zero,
              title: const Text('Position (X / Y)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              initiallyExpanded: false,
              children: [
                _label('Horizontal X: ${(posX * 100).round()}%'),
                Slider(
                  value: posX.clamp(0.05, 0.95),
                  min: 0.05,
                  max: 0.95,
                  onChanged: (v) => _set(CaptionOverrides(position: 'custom', x: v, y: posY)),
                ),
                _label('Vertical Y: ${(posY * 100).round()}%'),
                Slider(
                  value: posY.clamp(0.08, 0.92),
                  min: 0.08,
                  max: 0.92,
                  onChanged: (v) => _set(CaptionOverrides(position: 'custom', x: posX, y: v)),
                ),
                Padding(padding: const EdgeInsets.only(bottom: 10), child: _position()),
              ],
            ),
          if (t.canEdit('colors') || t.canEdit('motionIntensity'))
            ExpansionTile(
              key: const ValueKey('customize-sec-color'),
              tilePadding: EdgeInsets.zero,
              title: const Text('Color & Motion', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              initiallyExpanded: true,
              children: [
                if (t.canEdit('colors')) _colors(),
                if (t.canEdit('motionIntensity')) _motion(),
                const SizedBox(height: 8),
              ],
            ),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              TextButton.icon(
                key: const ValueKey('customize-reset'),
                onPressed: widget.onReset,
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('Reset to template'),
              ),
              FilledButton(
                key: const ValueKey('customize-apply'),
                onPressed: () => widget.onApply(
                  CaptionOverrides(
                    colors: o.colors,
                    sizePx: o.sizePx,
                    position: o.position,
                    x: o.x,
                    y: o.y,
                    textCase: o.textCase,
                    maxWords: o.maxWords,
                    motionIntensity: o.motionIntensity,
                    fontFamily: _selectedFont,
                    fontWeight: _fontWeight,
                    letterSpacingEm: _letterSpacingEm,
                    lineHeight: _lineHeight,
                    strokeWidthPx: _strokeWidthPx,
                    bgOpacity: _bgOpacity,
                    align: _align,
                    underline: _underline,
                  ),
                  zone,
                ),
                child: const Text('Apply'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A 9:16 mini frame: the safe zone of [zone] outlined, and a handle for the caption block's centre that can only
/// be dragged inside it (SafeZonePlatform.clampCentre with the block's size).
class CaptionDragPad extends StatelessWidget {
  const CaptionDragPad({
    super.key,
    required this.zone,
    required this.x,
    required this.y,
    required this.block,
    required this.onChanged,
    this.width = 96,
  });

  final SafeZonePlatform zone;
  final double x, y;

  /// Caption block size as frame fractions.
  final Size block;
  final ValueChanged<Offset> onChanged;
  final double width;

  @override
  Widget build(BuildContext context) {
    final h = width * 16 / 9;
    final r = zone.safeFraction;
    final c = zone.clampCentre(x, y, blockW: block.width, blockH: block.height);
    void move(Offset local) => onChanged(zone.clampCentre(local.dx / width, local.dy / h, blockW: block.width, blockH: block.height));
    return GestureDetector(
      onPanStart: (d) => move(d.localPosition),
      onPanUpdate: (d) => move(d.localPosition),
      onTapDown: (d) => move(d.localPosition),
      child: Container(
        width: width,
        height: h,
        decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(8), border: Border.all(color: AppTheme.border)),
        child: Stack(
          children: [
            Positioned(
              left: r.left * width,
              top: r.top * h,
              width: r.width * width,
              height: r.height * h,
              child: Container(decoration: BoxDecoration(border: Border.all(color: const Color(0xFF00E5FF), width: 1))),
            ),
            Positioned(
              left: (c.dx - block.width / 2) * width,
              top: (c.dy - block.height / 2) * h,
              width: block.width * width,
              height: (block.height * h).clamp(6.0, h),
              child: Container(
                key: const ValueKey('caption-drag-handle'),
                decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(3)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CustomColorDialog extends StatefulWidget {
  const _CustomColorDialog({
    required this.roleName,
    required this.initialColor,
  });

  final String roleName;
  final Color initialColor;

  @override
  State<_CustomColorDialog> createState() => _CustomColorDialogState();
}

class _CustomColorDialogState extends State<_CustomColorDialog> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initialColor);
  late final TextEditingController _hexCtl = TextEditingController(
    text: _CaptionCustomizeSheetState._toHex(widget.initialColor),
  );

  @override
  void dispose() {
    _hexCtl.dispose();
    super.dispose();
  }

  void _syncHsv(HSVColor next) {
    setState(() {
      _hsv = next;
      _hexCtl.text = _CaptionCustomizeSheetState._toHex(next.toColor());
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Custom ${widget.roleName} color'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 44,
              decoration: BoxDecoration(
                color: _hsv.toColor(),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Theme.of(context).colorScheme.outline),
              ),
            ),
            const SizedBox(height: 12),
            Text('Hue (${_hsv.hue.round()}°)', style: const TextStyle(fontSize: 12)),
            Slider(
              value: _hsv.hue,
              min: 0,
              max: 360,
              onChanged: (v) => _syncHsv(_hsv.withHue(v)),
            ),
            Text('Saturation (${(_hsv.saturation * 100).round()}%)', style: const TextStyle(fontSize: 12)),
            Slider(
              value: _hsv.saturation,
              min: 0,
              max: 1,
              onChanged: (v) => _syncHsv(_hsv.withSaturation(v)),
            ),
            Text('Brightness (${(_hsv.value * 100).round()}%)', style: const TextStyle(fontSize: 12)),
            Slider(
              value: _hsv.value,
              min: 0,
              max: 1,
              onChanged: (v) => _syncHsv(_hsv.withValue(v)),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('custom-color-hex'),
              controller: _hexCtl,
              decoration: const InputDecoration(
                labelText: 'HEX (#RRGGBB)',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: (raw) {
                final h = raw.trim().replaceFirst('#', '');
                if (RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(h)) {
                  setState(() {
                    _hsv = HSVColor.fromColor(_CaptionCustomizeSheetState._color('#$h'));
                  });
                }
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          key: const ValueKey('custom-color-save'),
          onPressed: () {
            final raw = _hexCtl.text.trim().replaceFirst('#', '');
            final hex = RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(raw)
                ? '#${raw.toUpperCase()}'
                : _CaptionCustomizeSheetState._toHex(_hsv.toColor());
            Navigator.of(context).pop(hex);
          },
          child: const Text('Use Color'),
        ),
      ],
    );
  }
}
