import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/native_engine/edit_ir.dart';

/// Deterministic curve evaluator matching Android `CurveLut` in `ColorGradeGl.kt`.
double sampleToneCurve(List<IrCurvePoint> points, double x) {
  if (points.isEmpty) return x.clamp(0.0, 1.0);
  final pts = <IrCurvePoint>[
    if (points.first.x > 0.001) IrCurvePoint(0.0, points.first.y),
    ...points,
    if (points.last.x < 0.999) IrCurvePoint(1.0, points.last.y),
  ];
  if (pts.length == 1) return pts.first.y.clamp(0.0, 1.0);
  if (x <= pts.first.x) return pts.first.y.clamp(0.0, 1.0);
  if (x >= pts.last.x) return pts.last.y.clamp(0.0, 1.0);

  var idx = 0;
  while (idx < pts.length - 2 && x > pts[idx + 1].x) {
    idx++;
  }
  final p1 = pts[idx];
  final p2 = pts[idx + 1];
  final span = math.max(1e-5, p2.x - p1.x);
  final t = ((x - p1.x) / span).clamp(0.0, 1.0);
  final p0 = idx == 0 ? p1 : pts[idx - 1];
  final p3 = idx + 2 >= pts.length ? p2 : pts[idx + 2];
  final m1 = idx == 0 ? (p2.y - p1.y) : 0.5 * ((p2.y - p0.y) / math.max(1e-5, p2.x - p0.x)) * span;
  final m2 = idx + 1 == pts.length - 1
      ? (p2.y - p1.y)
      : 0.5 * ((p3.y - p1.y) / math.max(1e-5, p3.x - p1.x)) * span;
  final t2 = t * t;
  final t3 = t2 * t;
  final y = (2 * t3 - 3 * t2 + 1) * p1.y + (t3 - 2 * t2 + t) * m1 + (-2 * t3 + 3 * t2) * p2.y + (t3 - t2) * m2;
  return y.clamp(0.0, 1.0);
}

/// 256×1 RGBA curve LUT bytes (master composed before each R/G/B curve).
Uint8List buildCurveLutBytes(IrRgbCurves? curves) {
  final out = Uint8List(256 * 4);
  for (var i = 0; i < 256; i++) {
    final x = i / 255.0;
    final m = (curves == null || curves.master.isEmpty) ? x : sampleToneCurve(curves.master, x);
    final r = (curves == null || curves.red.isEmpty) ? m : sampleToneCurve(curves.red, m);
    final g = (curves == null || curves.green.isEmpty) ? m : sampleToneCurve(curves.green, m);
    final b = (curves == null || curves.blue.isEmpty) ? m : sampleToneCurve(curves.blue, m);
    out[i * 4] = (r * 255.0 + 0.5).floor().clamp(0, 255);
    out[i * 4 + 1] = (g * 255.0 + 0.5).floor().clamp(0, 255);
    out[i * 4 + 2] = (b * 255.0 + 0.5).floor().clamp(0, 255);
    out[i * 4 + 3] = 255;
  }
  return out;
}

List<double> wheelToVec4(IrColorWheel? w) {
  if (w == null || w.isNeutral) return const [0, 0, 0, 0];
  final rad = w.hue * math.pi / 180.0;
  final mag = w.amount.clamp(0.0, 1.0) * 0.35;
  return [
    math.cos(rad) * mag,
    math.cos(rad - 2.0 * math.pi / 3.0) * mag,
    math.cos(rad + 2.0 * math.pi / 3.0) * mag,
    w.luma.clamp(-1.0, 1.0),
  ];
}

/// Applies the pro GLSL grading shader (`shaders/color_grade.frag`) over [child],
/// matching Android Media3 `ColorGradeGlEffect`. Safely returns [child] when shader
/// filters are unsupported (e.g. headless software widget tests).
class ColorGraded extends StatefulWidget {
  const ColorGraded({super.key, required this.filter, required this.child});
  final EditIrFilter filter;
  final Widget child;

  @override
  State<ColorGraded> createState() => _ColorGradedState();
}

class _ColorGradedState extends State<ColorGraded> {
  static final Future<ui.FragmentProgram> _program = ui.FragmentProgram.fromAsset('shaders/color_grade.frag');
  ui.Image? _lutImage;
  String _lutKey = '';

  @override
  void initState() {
    super.initState();
    _syncLut();
  }

  @override
  void didUpdateWidget(covariant ColorGraded oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncLut();
  }

  @override
  void dispose() {
    _lutImage?.dispose();
    super.dispose();
  }

  String _curvesKey(IrRgbCurves? c) {
    if (c == null || c.isNeutral) return 'id';
    return '${c.toJson()}';
  }

  void _syncLut() {
    if (!ui.ImageFilter.isShaderFilterSupported) return;
    final key = _curvesKey(widget.filter.rgbCurves);
    if (key == _lutKey && _lutImage != null) return;
    _lutKey = key;
    final bytes = buildCurveLutBytes(widget.filter.rgbCurves);
    ui.decodeImageFromPixels(bytes, 256, 1, ui.PixelFormat.rgba8888, (img) {
      if (!mounted || _lutKey != key) {
        img.dispose();
        return;
      }
      final prev = _lutImage;
      setState(() => _lutImage = img);
      prev?.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.filter;
    if (!f.needsGlShader || !ui.ImageFilter.isShaderFilterSupported) return widget.child;
    final lut = _lutImage;
    if (lut == null) return widget.child;
    return FutureBuilder<ui.FragmentProgram>(
      future: _program,
      builder: (context, snap) {
        final program = snap.data;
        if (program == null) return widget.child;
        final shader = program.fragmentShader();
        var i = 2; // 0..1 is engine-bound uSize
        shader.setFloat(i++, f.highlights);
        shader.setFloat(i++, f.shadows);
        shader.setFloat(i++, f.whites);
        shader.setFloat(i++, f.vibrance);
        shader.setFloat(i++, f.sharpen);
        shader.setFloat(i++, f.noiseReduction);
        for (final v in wheelToVec4(f.colorWheels?.lift)) {
          shader.setFloat(i++, v);
        }
        for (final v in wheelToVec4(f.colorWheels?.gamma)) {
          shader.setFloat(i++, v);
        }
        for (final v in wheelToVec4(f.colorWheels?.gain)) {
          shader.setFloat(i++, v);
        }
        shader.setFloat(i++, (f.rgbCurves != null && !f.rgbCurves!.isNeutral) ? 1.0 : 0.0);
        shader.setFloat(i++, f.hsl.values.any((b) => !b.isNeutral) ? 1.0 : 0.0);
        for (final bandKey in hslBandOrder) {
          final b = f.hsl[bandKey];
          shader.setFloat(i++, b?.h ?? 0.0);
          shader.setFloat(i++, b?.s ?? 0.0);
          shader.setFloat(i++, b?.l ?? 0.0);
        }
        shader.setImageSampler(1, lut);
        try {
          return ImageFiltered(imageFilter: ui.ImageFilter.shader(shader), child: widget.child);
        } catch (_) {
          return widget.child;
        }
      },
    );
  }
}
