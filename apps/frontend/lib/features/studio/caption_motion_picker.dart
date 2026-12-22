import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'text_motion.dart';

/// Selected `In` / `Hold` / `Out` motion triplet for a caption or text track.
class CaptionMotionSelection {
  const CaptionMotionSelection({
    this.enterType = 'none',
    this.holdType = 'none',
    this.exitType = 'none',
    this.enterMs = 300,
    this.holdPeriodMs = 1200,
    this.exitMs = 260,
  });

  final String enterType;
  final String holdType;
  final String exitType;
  final int enterMs;
  final int holdPeriodMs;
  final int exitMs;

  Map<String, dynamic> toStylePatch() => {
    'enter': enterType == 'none' ? null : {'type': enterType, 'durationMs': enterMs},
    'loop': holdType == 'none' ? null : {'type': holdType, 'periodMs': holdPeriodMs},
    'exit': exitType == 'none' ? null : {'type': exitType, 'durationMs': exitMs},
  };

  static CaptionMotionSelection fromStyle(Map<String, dynamic>? style) {
    if (style == null) return const CaptionMotionSelection();
    final en = style['enter'];
    final lp = style['loop'];
    final ex = style['exit'];
    return CaptionMotionSelection(
      enterType: en is Map && en['type'] is String ? en['type'] as String : 'none',
      enterMs: en is Map && en['durationMs'] is num ? (en['durationMs'] as num).toInt() : 300,
      holdType: lp is Map && lp['type'] is String ? lp['type'] as String : 'none',
      holdPeriodMs: lp is Map && lp['periodMs'] is num ? (lp['periodMs'] as num).toInt() : 1200,
      exitType: ex is Map && ex['type'] is String ? ex['type'] as String : 'none',
      exitMs: ex is Map && ex['durationMs'] is num ? (ex['durationMs'] as num).toInt() : 260,
    );
  }

  CaptionMotionSelection copyWith({String? enterType, String? holdType, String? exitType}) => CaptionMotionSelection(
    enterType: enterType ?? this.enterType,
    holdType: holdType ?? this.holdType,
    exitType: exitType ?? this.exitType,
    enterMs: enterMs,
    holdPeriodMs: holdPeriodMs,
    exitMs: exitMs,
  );
}

/// 3-tab `In | Hold | Out` grouped motion picker with live animated `Aa` chips,
/// modeled on professional caption studios and powered by [textMotionAt].
class CaptionMotionPickerSheet extends StatefulWidget {
  const CaptionMotionPickerSheet({
    super.key,
    required this.initial,
    required this.onApply,
    this.animate = true,
  });

  final CaptionMotionSelection initial;
  final ValueChanged<CaptionMotionSelection> onApply;
  final bool animate;

  @override
  State<CaptionMotionPickerSheet> createState() => _CaptionMotionPickerSheetState();
}

class _CaptionMotionPickerSheetState extends State<CaptionMotionPickerSheet> with TickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this);
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  late CaptionMotionSelection _sel = widget.initial;

  @override
  void initState() {
    super.initState();
    if (widget.animate) _clock.repeat();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _clock.dispose();
    super.dispose();
  }

  Widget _buildGrid(List<MotionGroup> groups, String selected, ValueChanged<String> onPick, String slot) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      children: [
        for (final g in groups) ...[
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 8),
            child: Text(
              g.label,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final id in g.items)
                _MotionAaChip(
                  key: Key('motion.$slot.$id'),
                  id: id,
                  slot: slot,
                  label: textMotionLabels[id] ?? id,
                  selected: selected == id,
                  clock: _clock,
                  animate: widget.animate,
                  onTap: () => onPick(id),
                ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.72,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(width: 36, height: 4, decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(2))),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: [
                    const Expanded(child: Text('Caption Motion', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                    TextButton(
                      onPressed: () => setState(() => _sel = const CaptionMotionSelection()),
                      child: const Text('Clear all'),
                    ),
                    FilledButton(
                      key: const Key('motion.apply'),
                      onPressed: () {
                        widget.onApply(_sel);
                        Navigator.of(context).pop();
                      },
                      child: const Text('Apply'),
                    ),
                  ],
                ),
              ),
              TabBar(
                controller: _tabs,
                tabs: [
                  Tab(text: 'In (${textMotionLabels[_sel.enterType] ?? 'None'})'),
                  Tab(text: 'Hold (${textMotionLabels[_sel.holdType] ?? 'None'})'),
                  Tab(text: 'Out (${textMotionLabels[_sel.exitType] ?? 'None'})'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabs,
                  children: [
                    _buildGrid(textInOutMotionGroups, _sel.enterType, (id) => setState(() => _sel = _sel.copyWith(enterType: id)), 'in'),
                    _buildGrid(textHoldMotionGroups, _sel.holdType, (id) => setState(() => _sel = _sel.copyWith(holdType: id)), 'hold'),
                    _buildGrid(textInOutMotionGroups, _sel.exitType, (id) => setState(() => _sel = _sel.copyWith(exitType: id)), 'out'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showCaptionMotionPickerSheet(
  BuildContext context, {
  required CaptionMotionSelection initial,
  required ValueChanged<CaptionMotionSelection> onApply,
  bool animate = true,
}) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  builder: (_) => CaptionMotionPickerSheet(initial: initial, onApply: onApply, animate: animate),
);

class _MotionAaChip extends StatelessWidget {
  const _MotionAaChip({
    super.key,
    required this.id,
    required this.slot,
    required this.label,
    required this.selected,
    required this.clock,
    required this.animate,
    required this.onTap,
  });

  final String id;
  final String slot;
  final String label;
  final bool selected;
  final AnimationController clock;
  final bool animate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final styleMap = <String, dynamic>{
      if (slot == 'in' && id != 'none') 'enter': {'type': id, 'durationMs': 600},
      if (slot == 'hold' && id != 'none') 'loop': {'type': id, 'periodMs': 1200},
      if (slot == 'out' && id != 'none') 'exit': {'type': id, 'durationMs': 600},
    };
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 78,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary.withValues(alpha: 0.14) : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? AppTheme.primary : cs.outlineVariant.withValues(alpha: 0.5), width: selected ? 1.6 : 1),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 30,
              child: Center(
                child: AnimatedBuilder(
                  animation: clock,
                  builder: (_, _) {
                    final tMs = animate ? (clock.value * 1600).round() : (slot == 'in' ? 280 : slot == 'out' ? 1320 : 600);
                    final m = id == 'none' ? TextMotion.none : textMotionAt(styleMap, 0, 1600, tMs);
                    final txt = id == 'rainbow'
                        ? HSLColor.fromAHSL(1.0, m.hueShiftDeg % 360.0, 0.9, 0.62).toColor()
                        : (selected ? AppTheme.primary : cs.onSurface);
                    Widget w = Text(
                      (m.reveal < 0.99) ? (m.reveal > 0.45 ? 'Aa' : 'A') : 'Aa',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: txt),
                    );
                    if (m.blurPx > 0.4) {
                      w = ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: m.blurPx * 0.25, sigmaY: m.blurPx * 0.25), child: w);
                    }
                    final matrix = Matrix4.identity()..setEntry(0, 1, math.tan(m.skewXDeg * math.pi / 180));
                    return Opacity(
                      opacity: m.opacity,
                      child: Transform.translate(
                        offset: Offset(m.dx * 34, m.dy * 22),
                        child: Transform(
                          alignment: Alignment.center,
                          transform: matrix,
                          child: Transform.rotate(
                            angle: m.rotationDeg * math.pi / 180,
                            child: Transform.scale(scale: m.scale.clamp(0.45, 1.45), child: w),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 10, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}
