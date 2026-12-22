import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/native_engine/edit_ir.dart';
import '../../core/theme/app_theme.dart';
import 'color_graded.dart';

const _hslColors = <String, (String, Color)>{
  'red': ('Red', Color(0xFFEF4444)),
  'orange': ('Orange', Color(0xFFF97316)),
  'yellow': ('Yellow', Color(0xFFFACC15)),
  'green': ('Green', Color(0xFF22C55E)),
  'aqua': ('Aqua', Color(0xFF06B6D4)),
  'blue': ('Blue', Color(0xFF3B82F6)),
  'purple': ('Purple', Color(0xFFA855F7)),
  'magenta': ('Magenta', Color(0xFFEC4899)),
};

/// 8-band selective HSL editor (Red, Orange, Yellow, Green, Aqua, Blue, Purple, Magenta).
class ProHslEditor extends StatefulWidget {
  const ProHslEditor({super.key, required this.filter, required this.onChanged});
  final EditIrFilter filter;
  final ValueChanged<EditIrFilter> onChanged;

  @override
  State<ProHslEditor> createState() => _ProHslEditorState();
}

class _ProHslEditorState extends State<ProHslEditor> {
  String _band = 'red';

  void _update(HslBand next) {
    final map = Map<String, HslBand>.from(widget.filter.hsl);
    if (next.isNeutral) {
      map.remove(_band);
    } else {
      map[_band] = next;
    }
    widget.onChanged(widget.filter.copyWith(hsl: map));
  }

  Widget _row(String label, double v, ValueChanged<double> on) {
    final pct = (v * 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
            Text('${pct > 0 ? '+' : ''}$pct', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: pct == 0 ? AppTheme.textSecondary : AppTheme.primary)),
          ],
        ),
        Slider(value: v.clamp(-1.0, 1.0), min: -1, max: 1, divisions: 40, onChanged: on),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cur = widget.filter.hsl[_band] ?? const HslBand();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            for (final key in hslBandOrder)
              Builder(builder: (_) {
                final info = _hslColors[key]!;
                final active = _band == key;
                final modified = !(widget.filter.hsl[key]?.isNeutral ?? true);
                return GestureDetector(
                  key: Key('adjust.hsl.$key'),
                  onTap: () => setState(() => _band = key),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: info.$2,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: active ? Colors.white : (modified ? AppTheme.primary : Colors.transparent),
                            width: active ? 2.5 : 1.5,
                          ),
                        ),
                      ),
                      if (modified)
                        Container(width: 4, height: 4, margin: const EdgeInsets.only(top: 2), decoration: BoxDecoration(color: AppTheme.primary, shape: BoxShape.circle)),
                    ],
                  ),
                );
              }),
          ],
        ),
        const SizedBox(height: 10),
        Text(_hslColors[_band]!.$1, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        _row('Hue', cur.h, (v) => _update(cur.copyWith(h: v))),
        _row('Saturation', cur.s, (v) => _update(cur.copyWith(s: v))),
        _row('Luminance', cur.l, (v) => _update(cur.copyWith(l: v))),
      ],
    );
  }
}

/// Interactive 3-way color wheels (`Shadows` / `Midtones` / `Highlights`).
class ProColorWheelsEditor extends StatefulWidget {
  const ProColorWheelsEditor({super.key, required this.filter, required this.onChanged});
  final EditIrFilter filter;
  final ValueChanged<EditIrFilter> onChanged;

  @override
  State<ProColorWheelsEditor> createState() => _ProColorWheelsEditorState();
}

class _ProColorWheelsEditorState extends State<ProColorWheelsEditor> {
  int _sel = 0; // 0=Lift/Shadows, 1=Gamma/Midtones, 2=Gain/Highlights

  IrColorWheel _curWheel() {
    final w = widget.filter.colorWheels;
    return switch (_sel) {
      0 => w?.lift ?? const IrColorWheel(),
      1 => w?.gamma ?? const IrColorWheel(),
      _ => w?.gain ?? const IrColorWheel(),
    };
  }

  void _setWheel(IrColorWheel next) {
    final cur = widget.filter.colorWheels ?? const IrColorWheels();
    final updated = switch (_sel) {
      0 => cur.copyWith(lift: next),
      1 => cur.copyWith(gamma: next),
      _ => cur.copyWith(gain: next),
    };
    widget.onChanged(
      updated.isNeutral
          ? widget.filter.copyWith(clearWheels: true)
          : widget.filter.copyWith(colorWheels: updated),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cur = _curWheel();
    const labels = ['Shadows', 'Midtones', 'Highlights'];
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < 3; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(
                  key: Key('adjust.wheel.tab.$i'),
                  label: Text(labels[i], style: const TextStyle(fontSize: 11.5)),
                  selected: _sel == i,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _sel = i),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        GestureDetector(
          key: const Key('adjust.wheel.disc'),
          onDoubleTap: () => _setWheel(const IrColorWheel()),
          onPanUpdate: (d) {
            const sz = 148.0;
            final center = const Offset(sz / 2, sz / 2);
            final vec = d.localPosition - center;
            final amt = (vec.distance / (sz / 2)).clamp(0.0, 1.0);
            final deg = (math.atan2(vec.dy, vec.dx) * 180 / math.pi + 360) % 360;
            _setWheel(cur.copyWith(hue: deg, amount: amt));
          },
          onTapDown: (d) {
            const sz = 148.0;
            final center = const Offset(sz / 2, sz / 2);
            final vec = d.localPosition - center;
            final amt = (vec.distance / (sz / 2)).clamp(0.0, 1.0);
            final deg = (math.atan2(vec.dy, vec.dx) * 180 / math.pi + 360) % 360;
            _setWheel(cur.copyWith(hue: deg, amount: amt));
          },
          child: SizedBox(
            width: 148,
            height: 148,
            child: CustomPaint(painter: _ColorWheelPainter(cur)),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            const Text('Luma', style: TextStyle(fontSize: 12)),
            Expanded(
              child: Slider(
                value: cur.luma.clamp(-1.0, 1.0),
                min: -1,
                max: 1,
                divisions: 40,
                onChanged: (v) => _setWheel(cur.copyWith(luma: v)),
              ),
            ),
            SizedBox(
              width: 34,
              child: Text('${(cur.luma * 100).round()}', textAlign: TextAlign.end, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        Text('Double-tap wheel to reset ${labels[_sel].toLowerCase()}.', style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted)),
      ],
    );
  }
}

class _ColorWheelPainter extends CustomPainter {
  _ColorWheelPainter(this.wheel);
  final IrColorWheel wheel;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 2;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const SweepGradient(
          colors: [
            Color(0xFFFF0000),
            Color(0xFFFFFF00),
            Color(0xFF00FF00),
            Color(0xFF00FFFF),
            Color(0xFF0000FF),
            Color(0xFFFF00FF),
            Color(0xFFFF0000),
          ],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFF808080), Color(0x00808080)],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    canvas.drawCircle(c, r, Paint()..style = PaintingStyle.stroke..color = Colors.white24..strokeWidth = 1.5);
    final rad = wheel.hue * math.pi / 180;
    final puck = Offset(c.dx + math.cos(rad) * wheel.amount * r, c.dy + math.sin(rad) * wheel.amount * r);
    canvas.drawCircle(puck, 9, Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 2.5);
    canvas.drawCircle(puck, 6, Paint()..color = Colors.black45);
  }

  @override
  bool shouldRepaint(covariant _ColorWheelPainter oldDelegate) =>
      oldDelegate.wheel.hue != wheel.hue || oldDelegate.wheel.amount != wheel.amount;
}

/// Interactive RGB Tone Curves editor (`RGB`, `R`, `G`, `B`) driving the real 256-entry GLSL LUT.
class ProCurvesEditor extends StatefulWidget {
  const ProCurvesEditor({super.key, required this.filter, required this.onChanged});
  final EditIrFilter filter;
  final ValueChanged<EditIrFilter> onChanged;

  @override
  State<ProCurvesEditor> createState() => _ProCurvesEditorState();
}

class _ProCurvesEditorState extends State<ProCurvesEditor> {
  String _channel = 'master'; // master | red | green | blue
  int? _dragging;

  List<IrCurvePoint> _currentPoints() {
    final c = widget.filter.rgbCurves;
    final raw = switch (_channel) {
      'red' => c?.red ?? const [],
      'green' => c?.green ?? const [],
      'blue' => c?.blue ?? const [],
      _ => c?.master ?? const [],
    };
    if (raw.length >= 2) return List<IrCurvePoint>.from(raw);
    return const [IrCurvePoint(0.0, 0.0), IrCurvePoint(0.25, 0.25), IrCurvePoint(0.5, 0.5), IrCurvePoint(0.75, 0.75), IrCurvePoint(1.0, 1.0)];
  }

  void _setPoints(List<IrCurvePoint> pts) {
    final sorted = [...pts]..sort((a, b) => a.x.compareTo(b.x));
    final cur = widget.filter.rgbCurves ?? const IrRgbCurves();
    final updated = switch (_channel) {
      'red' => cur.copyWith(red: sorted),
      'green' => cur.copyWith(green: sorted),
      'blue' => cur.copyWith(blue: sorted),
      _ => cur.copyWith(master: sorted),
    };
    widget.onChanged(widget.filter.copyWith(rgbCurves: updated));
  }

  void _resetChannel() {
    final cur = widget.filter.rgbCurves ?? const IrRgbCurves();
    final updated = switch (_channel) {
      'red' => cur.copyWith(red: const []),
      'green' => cur.copyWith(green: const []),
      'blue' => cur.copyWith(blue: const []),
      _ => cur.copyWith(master: const []),
    };
    widget.onChanged(
      updated.isNeutral
          ? widget.filter.copyWith(clearCurves: true)
          : widget.filter.copyWith(rgbCurves: updated),
    );
  }

  Color _lineColor() => switch (_channel) {
        'red' => const Color(0xFFEF4444),
        'green' => const Color(0xFF22C55E),
        'blue' => const Color(0xFF3B82F6),
        _ => Colors.white,
      };

  @override
  Widget build(BuildContext context) {
    final pts = _currentPoints();
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final (k, lbl) in const [('master', 'RGB'), ('red', 'R'), ('green', 'G'), ('blue', 'B')])
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(
                  key: Key('adjust.curve.$k'),
                  label: Text(lbl, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  selected: _channel == k,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() {
                    _channel = k;
                    _dragging = null;
                  }),
                ),
              ),
            IconButton(
              tooltip: 'Reset channel curve',
              icon: const Icon(Icons.refresh_rounded, size: 18),
              onPressed: _resetChannel,
            ),
          ],
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (_, box) {
            final w = math.min(box.maxWidth, 260.0);
            const h = 152.0;
            return Center(
              child: GestureDetector(
                key: const Key('adjust.curve.canvas'),
                onPanStart: (d) {
                  final nx = (d.localPosition.dx / w).clamp(0.0, 1.0);
                  final ny = (1.0 - d.localPosition.dy / h).clamp(0.0, 1.0);
                  var best = 0;
                  var bestDist = 999.0;
                  for (var i = 0; i < pts.length; i++) {
                    final dist = (pts[i].x - nx).abs() + (pts[i].y - ny).abs();
                    if (dist < bestDist) {
                      bestDist = dist;
                      best = i;
                    }
                  }
                  setState(() => _dragging = best);
                },
                onPanUpdate: (d) {
                  final idx = _dragging;
                  if (idx == null || idx < 0 || idx >= pts.length) return;
                  final nx = (d.localPosition.dx / w).clamp(0.0, 1.0);
                  final ny = (1.0 - d.localPosition.dy / h).clamp(0.0, 1.0);
                  final next = List<IrCurvePoint>.from(pts);
                  final lockedX = idx == 0 ? 0.0 : (idx == pts.length - 1 ? 1.0 : nx.clamp(pts[idx - 1].x + 0.04, pts[idx + 1].x - 0.04));
                  next[idx] = IrCurvePoint(lockedX, ny);
                  _setPoints(next);
                },
                onPanEnd: (_) => setState(() => _dragging = null),
                child: Container(
                  width: w,
                  height: h,
                  decoration: BoxDecoration(
                    color: const Color(0xFF101216),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: CustomPaint(painter: _CurvePainter(pts, _lineColor())),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Shadows', style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted)),
            Text('Midtones', style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted)),
            Text('Highlights', style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted)),
          ],
        ),
      ],
    );
  }
}

class _CurvePainter extends CustomPainter {
  _CurvePainter(this.points, this.color);
  final List<IrCurvePoint> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()..color = Colors.white12..strokeWidth = 1;
    for (var i = 1; i < 4; i++) {
      final gx = size.width * i / 4;
      final gy = size.height * i / 4;
      canvas.drawLine(Offset(gx, 0), Offset(gx, size.height), grid);
      canvas.drawLine(Offset(0, gy), Offset(size.width, gy), grid);
    }
    canvas.drawLine(Offset(0, size.height), Offset(size.width, 0), Paint()..color = Colors.white24..strokeWidth = 1);
    final path = Path();
    for (var i = 0; i <= 64; i++) {
      final x = i / 64.0;
      final y = sampleToneCurve(points, x);
      final pt = Offset(x * size.width, (1.0 - y) * size.height);
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(path, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 2.5);
    for (final p in points) {
      final pt = Offset(p.x * size.width, (1.0 - p.y) * size.height);
      canvas.drawCircle(pt, 6, Paint()..color = color);
      canvas.drawCircle(pt, 6, Paint()..color = Colors.black54..style = PaintingStyle.stroke..strokeWidth = 1.5);
    }
  }

  @override
  bool shouldRepaint(covariant _CurvePainter oldDelegate) => true;
}
