import 'package:flutter/material.dart';

import '../../../core/native_engine/edit_ir.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../adjustment_presets_store.dart';
import '../studio_controller.dart';
import 'pro_clips_sync.dart';

/// Complete Grounded Pro Adjust & Color Grading Sheet:
/// Brightness, Contrast, Exposure, Highlights, Shadows, Whites, Blacks, Clarity,
/// Saturation, Vibrance, 8-Band Selective HSL, Temperature, Tint, Sharpness,
/// Vignette, Fade, Noise Reduction, Clip Opacity, Apply Scope, & Saved Presets.
Future<void> showProAdjustSheet(
  BuildContext context,
  StudioController c, {
  int? initialClipIndex,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF121214),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _ProAdjustSheet(
      controller: c,
      initialClipIndex: initialClipIndex ?? c.selectedClipIndex,
    ),
  );
}

class _ProAdjustSheet extends StatefulWidget {
  const _ProAdjustSheet({
    required this.controller,
    required this.initialClipIndex,
  });

  final StudioController controller;
  final int initialClipIndex;

  @override
  State<_ProAdjustSheet> createState() => _ProAdjustSheetState();
}

class _ProAdjustSheetState extends State<_ProAdjustSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 4, vsync: this);
  late EditIrFilter _f =
      widget.controller.ir?.clips[widget.initialClipIndex].filter ?? EditIrFilter();
  late double _opacity =
      widget.controller.ir?.clips[widget.initialClipIndex].opacity ?? 1.0;
  bool _applyToAll = true;
  String _hslBand = 'red';
  List<SavedAdjustmentPreset> _saved = const [];

  static const _hslColors = <String, (String, Color)>{
    'red': ('Red', Color(0xFFEF4444)),
    'orange': ('Orange', Color(0xFFF97316)),
    'yellow': ('Yellow', Color(0xFFFACC15)),
    'green': ('Green', Color(0xFF22C55E)),
    'aqua': ('Aqua', Color(0xFF06B6D4)),
    'blue': ('Blue', Color(0xFF3B82F6)),
    'purple': ('Purple', Color(0xFFA855F7)),
    'magenta': ('Magenta', Color(0xFFEC4899)),
  };

  @override
  void initState() {
    super.initState();
    AdjustmentPresetsStore.load().then((list) {
      if (mounted) setState(() => _saved = list);
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _commit({String? label}) {
    final targetIdx = _applyToAll ? null : widget.initialClipIndex;
    widget.controller.applyEdit(
      (ir) {
        var next = ProClipsSync.setClipFilter(ir, _f.isNeutral ? null : _f, index: targetIdx);
        next = ProClipsSync.setClipOpacity(next, _opacity, index: targetIdx);
        return next;
      },
      done: label ?? 'Adjusted color grade',
    );
  }

  Widget _slider(
    String label,
    double value,
    double neutral,
    double span,
    ValueChanged<double> onChanged, {
    bool oneSided = false,
  }) {
    final shown = ((value - neutral) / span * 100).round();
    final formatted = '${shown > 0 && !oneSided ? '+' : ''}$shown';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFF18181B),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: shown == 0 ? const Color(0xFF27272A) : AppTheme.primary),
              ),
              child: Text(
                formatted,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: shown == 0 ? const Color(0xFFA1A1AA) : AppTheme.primary,
                ),
              ),
            ),
          ],
        ),
        Slider(
          activeColor: AppTheme.primary,
          value: value.clamp(oneSided ? neutral : neutral - span, neutral + span),
          min: oneSided ? neutral : neutral - span,
          max: neutral + span,
          divisions: oneSided ? 20 : 40,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Future<void> _savePreset() async {
    final ctl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF121214),
        title: const Text('Save Adjust Preset', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: ctl,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(hintText: 'e.g. Clean Studio Daylight'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctl.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    final list = await AdjustmentPresetsStore.save(name, _f);
    if (mounted) {
      setState(() => _saved = list);
      showSuccess(context, 'Saved preset "$name"');
    }
  }

  Widget _buildHslTab() {
    final cur = _f.hsl[_hslBand] ?? const HslBand();
    void updateBand(HslBand next) {
      final map = Map<String, HslBand>.from(_f.hsl);
      if (next.isNeutral) {
        map.remove(_hslBand);
      } else {
        map[_hslBand] = next;
      }
      setState(() => _f = _f.copyWith(hsl: map));
      _commit(label: 'Updated HSL ($_hslBand)');
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Selective 8-Band HSL', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.center,
          children: [
            for (final key in hslBandOrder)
              Builder(builder: (_) {
                final info = _hslColors[key]!;
                final active = _hslBand == key;
                final modified = !(_f.hsl[key]?.isNeutral ?? true);
                return GestureDetector(
                  key: Key('adjust.hsl.$key'),
                  onTap: () => setState(() => _hslBand = key),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: info.$2,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: active ? Colors.white : (modified ? AppTheme.primary : Colors.white24),
                            width: active ? 2.5 : 1,
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(info.$1, style: TextStyle(fontSize: 10.5, color: active ? Colors.white : const Color(0xFFA1A1AA))),
                    ],
                  ),
                );
              }),
          ],
        ),
        const SizedBox(height: 16),
        _slider('Hue', cur.h, 0, 1, (v) => updateBand(cur.copyWith(h: v))),
        _slider('Saturation', cur.s, 0, 1, (v) => updateBand(cur.copyWith(s: v))),
        _slider('Lightness', cur.l, 0, 1, (v) => updateBand(cur.copyWith(l: v))),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final clipCount = widget.controller.ir?.clips.length ?? 1;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.80,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(width: 36, height: 4, decoration: BoxDecoration(color: const Color(0xFF3F3F46), borderRadius: BorderRadius.circular(4))),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: [
                  Icon(Icons.tune_rounded, color: AppTheme.primary, size: 20),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('Pro Adjust & Grade', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        _f = EditIrFilter();
                        _opacity = 1.0;
                      });
                      _commit(label: 'Reset adjustments');
                    },
                    child: const Text('Reset'),
                  ),
                  IconButton(
                    tooltip: 'Save preset',
                    icon: const Icon(Icons.bookmark_border_rounded, color: Colors.white70),
                    onPressed: _f.isNeutral ? null : _savePreset,
                  ),
                  IconButton(
                    icon: Icon(Icons.check_rounded, color: AppTheme.primary),
                    onPressed: () {
                      _commit();
                      Navigator.pop(context);
                    },
                  ),
                ],
              ),
            ),
            if (clipCount > 1)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _applyToAll ? 'Apply to all $clipCount clips' : 'Only clip ${widget.initialClipIndex + 1}',
                    style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                  ),
                  value: _applyToAll,
                  onChanged: (v) => setState(() => _applyToAll = v),
                ),
              ),
            TabBar(
              controller: _tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              indicatorColor: AppTheme.primary,
              labelColor: Colors.white,
              unselectedLabelColor: const Color(0xFFA1A1AA),
              tabs: const [
                Tab(text: 'Light'),
                Tab(text: 'Color'),
                Tab(text: 'HSL'),
                Tab(text: 'Detail & Presets'),
              ],
            ),
            const Divider(height: 1, color: Color(0xFF27272A)),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      _slider('Brightness', _f.brightness, 1, 1, (v) { setState(() => _f = _f.copyWith(brightness: v)); _commit(); }),
                      _slider('Contrast', _f.contrast, 1, 1, (v) { setState(() => _f = _f.copyWith(contrast: v)); _commit(); }),
                      _slider('Exposure', _f.exposure, 0, 1.5, (v) { setState(() => _f = _f.copyWith(exposure: v)); _commit(); }),
                      _slider('Highlights', _f.highlights, 0, 1, (v) { setState(() => _f = _f.copyWith(highlights: v)); _commit(); }),
                      _slider('Shadows', _f.shadows, 0, 1, (v) { setState(() => _f = _f.copyWith(shadows: v)); _commit(); }),
                      _slider('Whites', _f.whites, 0, 1, (v) { setState(() => _f = _f.copyWith(whites: v)); _commit(); }),
                      _slider('Blacks', _f.blacks, 0, 1, (v) { setState(() => _f = _f.copyWith(blacks: v)); _commit(); }),
                    ],
                  ),
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      _slider('Saturation', _f.saturation, 1, 1, (v) { setState(() => _f = _f.copyWith(saturation: v)); _commit(); }),
                      _slider('Vibrance', _f.vibrance, 0, 1, (v) { setState(() => _f = _f.copyWith(vibrance: v)); _commit(); }),
                      _slider('Temperature', _f.temperature, 0, 1, (v) { setState(() => _f = _f.copyWith(temperature: v)); _commit(); }),
                      _slider('Tint', _f.tint, 0, 1, (v) { setState(() => _f = _f.copyWith(tint: v)); _commit(); }),
                      const Divider(color: Color(0xFF27272A)),
                      const SizedBox(height: 6),
                      const Text('Clip Opacity', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                      Slider(
                        activeColor: AppTheme.primary,
                        value: _opacity,
                        min: 0.0,
                        max: 1.0,
                        divisions: 20,
                        label: '${(_opacity * 100).round()}%',
                        onChanged: (v) { setState(() => _opacity = v); _commit(label: 'Updated opacity'); },
                      ),
                    ],
                  ),
                  _buildHslTab(),
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      _slider('Clarity', _f.clarity, 0, 1, (v) { setState(() => _f = _f.copyWith(clarity: v)); _commit(); }),
                      _slider('Sharpness', _f.sharpen, 0, 1, (v) { setState(() => _f = _f.copyWith(sharpen: v)); _commit(); }, oneSided: true),
                      _slider('Vignette', _f.vignette, 0, 1, (v) { setState(() => _f = _f.copyWith(vignette: v)); _commit(); }, oneSided: true),
                      _slider('Fade', _f.fade, 0, 1, (v) { setState(() => _f = _f.copyWith(fade: v)); _commit(); }, oneSided: true),
                      _slider('Noise Reduction', _f.noiseReduction, 0, 1, (v) { setState(() => _f = _f.copyWith(noiseReduction: v)); _commit(); }, oneSided: true),
                      if (_saved.isNotEmpty) ...[
                        const Divider(color: Color(0xFF27272A)),
                        const SizedBox(height: 8),
                        const Text('Saved Adjustments', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final preset in _saved)
                              InputChip(
                                label: Text(preset.name),
                                onPressed: () {
                                  setState(() => _f = preset.filter);
                                  _commit(label: 'Loaded preset ${preset.name}');
                                },
                                onDeleted: () async {
                                  final next = await AdjustmentPresetsStore.delete(preset.id);
                                  if (mounted) setState(() => _saved = next);
                                },
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
