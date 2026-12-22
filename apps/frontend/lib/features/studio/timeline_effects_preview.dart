import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/native_engine/edit_ir.dart';

/// Live Flutter preview for ALL 14 timeline effects matching Android Media3
/// `TimelineEffects.kt` + `ExtendedEffectsGlEffect` in `ColorGradeGl.kt`.
class TimelineEffectsPreview extends StatelessWidget {
  const TimelineEffectsPreview({
    super.key,
    required this.effects,
    required this.playheadMs,
    required this.child,
  });

  final List<EditIrEffect> effects;
  final int playheadMs;
  final Widget child;

  static double? _progress(EditIrEffect e, double t) =>
      (t < e.startMs || t >= e.endMs || e.endMs <= e.startMs)
          ? null
          : (t - e.startMs) / (e.endMs - e.startMs);

  static double _holdEnv(EditIrEffect e, double t, [double rampMs = 150.0]) {
    final len = (e.endMs - e.startMs).toDouble();
    final r = math.max(1.0, math.min(rampMs, len / 3.0));
    return math.min(1.0, math.min((t - e.startMs) / r, (e.endMs - t) / r)).clamp(0.0, 1.0);
  }

  static double _flashAmt(EditIrEffect e, double p) =>
      e.intensity * (p < 0.2 ? p / 0.2 : 1.0 - (p - 0.2) / 0.8);

  static double _dipAmt(EditIrEffect e, double p) =>
      (1.0 - (2 * p - 1).abs()) * (0.4 + 0.6 * e.intensity);

  static List<double> _identity() => <double>[
        1, 0, 0, 0, 0,
        0, 1, 0, 0, 0,
        0, 0, 1, 0, 0,
        0, 0, 0, 1, 0,
      ];

  static List<double> _mulColor(List<double> a, List<double> b) {
    final out = List<double>.filled(20, 0);
    for (var r = 0; r < 4; r++) {
      for (var c = 0; c < 4; c++) {
        var s = 0.0;
        for (var k = 0; k < 4; k++) {
          s += a[r * 5 + k] * b[k * 5 + c];
        }
        out[r * 5 + c] = s;
      }
      var off = a[r * 5 + 4];
      for (var k = 0; k < 4; k++) {
        off += a[r * 5 + k] * b[k * 5 + 4];
      }
      out[r * 5 + 4] = off;
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    if (effects.isEmpty) return child;
    final t = playheadMs.toDouble();
    var dx = 0.0;
    var dy = 0.0;
    var scale = 1.0;
    var color = _identity();
    var hasColor = false;
    var vignette = 0.0;
    var rgbSplit = 0.0;
    var grain = 0.0;
    var glitch = 0.0;
    var blur = 0.0;
    var circleClose = 0.0;
    var rainbow = 0.0;

    for (final e in effects) {
      final p = _progress(e, t);
      if (p == null) continue;
      final env = _holdEnv(e, t, 120.0);
      switch (e.type) {
        case 'zoom_pulse':
          scale *= 1.0 + (0.06 + 0.14 * e.intensity) * math.sin(math.pi * p);
        case 'shake':
          final amp = 0.015 + 0.035 * e.intensity;
          final se = _holdEnv(e, t, 60.0);
          scale *= 1.0 + 2 * amp;
          dx += amp * math.sin(t * 0.091) * math.sin(t * 0.023 + 1.3) * se;
          dy += amp * math.sin(t * 0.077 + 0.7) * math.sin(t * 0.031) * se;
        case 'black_white':
          final k = math.min(1.0, 0.5 + 0.5 * e.intensity) * _holdEnv(e, t);
          double v(double lum, bool same) => (1 - k) * (same ? 1.0 : 0.0) + k * lum;
          color = _mulColor([
            v(0.2126, true), v(0.7152, false), v(0.0722, false), 0, 0,
            v(0.2126, false), v(0.7152, true), v(0.0722, false), 0, 0,
            v(0.2126, false), v(0.7152, false), v(0.0722, true), 0, 0,
            0, 0, 0, 1, 0,
          ], color);
          hasColor = true;
        case 'flash':
          final k = _flashAmt(e, p);
          final s = 1 - k;
          color = _mulColor([s, 0, 0, 0, k * 255, 0, s, 0, 0, k * 255, 0, 0, s, 0, k * 255, 0, 0, 0, 1, 0], color);
          hasColor = true;
        case 'fade_white':
          final k = _dipAmt(e, p);
          final s = 1 - k;
          color = _mulColor([s, 0, 0, 0, k * 255, 0, s, 0, 0, k * 255, 0, 0, s, 0, k * 255, 0, 0, 0, 1, 0], color);
          hasColor = true;
        case 'fade_black':
          final s = 1 - _dipAmt(e, p);
          color = _mulColor([s, 0, 0, 0, 0, 0, s, 0, 0, 0, 0, 0, s, 0, 0, 0, 0, 0, 1, 0], color);
          hasColor = true;
        case 'negative_flash':
          final k = _flashAmt(e, p);
          final s = 1 - 2 * k;
          color = _mulColor([s, 0, 0, 0, k * 255, 0, s, 0, 0, k * 255, 0, 0, s, 0, k * 255, 0, 0, 0, 1, 0], color);
          hasColor = true;
        case 'vignette':
          vignette = math.max(vignette, (0.35 + 0.5 * e.intensity) * _holdEnv(e, t));
        case 'rgb_split':
          rgbSplit = math.max(rgbSplit, e.intensity * env);
        case 'film_grain':
          grain = math.max(grain, e.intensity * env);
        case 'glitch_slice':
          glitch = math.max(glitch, e.intensity * env);
        case 'blur_in':
          blur = math.max(blur, (1.0 - p) * (0.4 + 0.6 * e.intensity));
        case 'circle_in':
          circleClose = math.max(circleClose, (1.0 - p).clamp(0.0, 1.0));
        case 'rainbow_tint':
          rainbow = math.max(rainbow, e.intensity * env);
      }
    }

    Widget w = child;
    if (blur > 0.001) {
      w = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: blur * 8.0, sigmaY: blur * 8.0),
        child: w,
      );
    }
    if (hasColor) {
      w = ColorFiltered(colorFilter: ColorFilter.matrix(color), child: w);
    }
    if (scale != 1.0 || dx != 0.0 || dy != 0.0) {
      w = Transform.translate(
        offset: Offset(dx * 140, dy * 140),
        child: Transform.scale(scale: scale, child: w),
      );
    }
    if (circleClose > 0.001) {
      w = ClipPath(clipper: _IrisClipper(1.0 - circleClose), child: w);
    }

    final overlays = <Widget>[];
    if (rgbSplit > 0.001 || glitch > 0.001) {
      final shift = (rgbSplit * 8.0) + (glitch * 6.0);
      overlays.add(IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              left: shift,
              right: -shift,
              top: 0,
              bottom: 0,
              child: ColoredBox(color: const Color(0xFFFF0033).withValues(alpha: ((rgbSplit + glitch) * 0.14).clamp(0.0, 0.28))),
            ),
            Positioned(
              left: -shift,
              right: shift,
              top: 0,
              bottom: 0,
              child: ColoredBox(color: const Color(0xFF00CCFF).withValues(alpha: ((rgbSplit + glitch) * 0.14).clamp(0.0, 0.28))),
            ),
            if (glitch > 0.001)
              CustomPaint(painter: _GlitchSlicesPainter(timeSec: t / 1000.0, strength: glitch)),
          ],
        ),
      ));
    }
    if (grain > 0.001) {
      overlays.add(IgnorePointer(child: CustomPaint(painter: _FilmGrainPainter(seed: (t / 41).floor(), strength: grain))));
    }
    if (rainbow > 0.001) {
      final phase = (t / 1000.0) * 1.4;
      Color hueCol(double off) => HSVColor.fromAHSV((rainbow * 0.34).clamp(0.0, 0.45), ((phase + off) * 120) % 360, 0.9, 1.0).toColor();
      overlays.add(IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [hueCol(0), hueCol(1), hueCol(2)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
      ));
    }
    if (vignette > 0.001) {
      overlays.add(IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              radius: 0.95,
              colors: [Colors.transparent, Colors.black.withValues(alpha: vignette.clamp(0.0, 0.9))],
            ),
          ),
        ),
      ));
    }

    if (overlays.isEmpty) return w;
    return Stack(fit: StackFit.expand, children: [w, ...overlays]);
  }
}

class _IrisClipper extends CustomClipper<Path> {
  _IrisClipper(this.openFraction);
  final double openFraction;

  @override
  Path getClip(Size size) {
    final maxR = math.sqrt(size.width * size.width + size.height * size.height) / 2;
    final r = (maxR * openFraction.clamp(0.01, 1.0));
    return Path()..addOval(Rect.fromCircle(center: Offset(size.width / 2, size.height / 2), radius: r));
  }

  @override
  bool shouldReclip(covariant _IrisClipper oldClipper) => oldClipper.openFraction != openFraction;
}

class _FilmGrainPainter extends CustomPainter {
  _FilmGrainPainter({required this.seed, required this.strength});
  final int seed;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    final rng = math.Random(seed);
    final count = (180 * strength).round().clamp(30, 260);
    final white = Paint()..color = Colors.white.withValues(alpha: (0.14 * strength).clamp(0.0, 0.25));
    final dark = Paint()..color = Colors.black.withValues(alpha: (0.16 * strength).clamp(0.0, 0.28));
    for (var i = 0; i < count; i++) {
      final p = i.isEven ? white : dark;
      canvas.drawRect(Rect.fromLTWH(rng.nextDouble() * size.width, rng.nextDouble() * size.height, 2.2, 2.2), p);
    }
  }

  @override
  bool shouldRepaint(covariant _FilmGrainPainter oldDelegate) => oldDelegate.seed != seed || oldDelegate.strength != strength;
}

class _GlitchSlicesPainter extends CustomPainter {
  _GlitchSlicesPainter({required this.timeSec, required this.strength});
  final double timeSec;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    final rng = math.Random((timeSec * 20).floor());
    final slices = (4 + 4 * strength).round();
    for (var i = 0; i < slices; i++) {
      final y = rng.nextDouble() * size.height;
      final h = 4.0 + rng.nextDouble() * 14.0;
      final shift = (rng.nextDouble() - 0.5) * size.width * 0.25 * strength;
      final paint = Paint()
        ..color = (i.isEven ? const Color(0xFF00F0FF) : const Color(0xFFFF0055))
            .withValues(alpha: (0.22 * strength).clamp(0.0, 0.35));
      canvas.drawRect(Rect.fromLTWH(shift, y, size.width, h), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GlitchSlicesPainter oldDelegate) => true;
}
