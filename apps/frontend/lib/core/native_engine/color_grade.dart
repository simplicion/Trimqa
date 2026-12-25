import 'dart:math' as math;

import 'edit_ir.dart';

/// Clip colour grade as one affine colour matrix matching `ProAdjustGlEffect`
/// (`color_grade.dart`), giving live Flutter `ColorFilter.matrix` preview parity.
const _lr = 0.2126, _lg = 0.7152, _lb = 0.0722;

typedef _Affine = List<double>;

_Affine _diag(double r, double g, double b, [double off = 0]) => [
      r, 0, 0, off,
      0, g, 0, off,
      0, 0, b, off,
    ];

_Affine _saturation(double s) {
  const l = [_lr, _lg, _lb];
  return [
    for (var r = 0; r < 3; r++) ...[for (var c = 0; c < 3; c++) (1 - s) * l[c] + (r == c ? s : 0), 0],
  ];
}

_Affine _after(_Affine step, _Affine first) => [
      for (var r = 0; r < 3; r++) ...[
        for (var c = 0; c < 3; c++)
          [for (var k = 0; k < 3; k++) step[r * 4 + k] * first[k * 4 + c]].reduce((a, b) => a + b),
        [for (var k = 0; k < 3; k++) step[r * 4 + k] * first[k * 4 + 3]].reduce((a, b) => a + b) + step[r * 4 + 3],
      ],
    ];

_Affine _preset(String p) => switch (p) {
      'NOIR_BW' => _saturation(0),
      'VIVID' => _saturation(1.25),
      'CINEMATIC_TEAL_ORANGE' => _diag(1.08, 1.0, 0.92),
      'VINTAGE_WARM' => _diag(1.1, 1.02, 0.85),
      'CYBER_NEON' => _diag(1.05, 0.9, 1.15),
      'GLOW' => _diag(1, 1, 1, 0.06),
      _ => _diag(1, 1, 1),
    };

/// Computes a row-major 3x4 affine grade matrix for preview + tests.
List<double> gradeAffine(EditIrFilter f) {
  var a = _preset(f.preset);
  if (f.exposure != 0) {
    final e = math.pow(2, f.exposure).toDouble();
    a = _after(_diag(e, e, e), a);
  }
  final effectiveContrast = (f.contrast * (1.0 + f.clarity * 0.16)).clamp(0.2, 2.5);
  if ((effectiveContrast - 1.0).abs() > 1e-4) {
    a = _after(_diag(effectiveContrast, effectiveContrast, effectiveContrast, 0.5 * (1 - effectiveContrast)), a);
  }
  final effSat = (f.saturation * (1.0 + f.vibrance * 0.25)).clamp(0.0, 2.5);
  if ((effSat - 1.0).abs() > 1e-4) a = _after(_saturation(effSat), a);
  if (f.temperature != 0 || f.tint != 0) {
    a = _after(
      _diag(
        1 + 0.12 * f.temperature + 0.05 * f.tint,
        1 - 0.1 * f.tint,
        1 - 0.12 * f.temperature + 0.05 * f.tint,
      ),
      a,
    );
  }
  final tonalOffset = 0.5 * (f.brightness - 1) + 0.08 * f.shadows + 0.08 * f.highlights + 0.07 * f.whites + 0.07 * f.blacks;
  if (tonalOffset.abs() > 1e-4) a = _after(_diag(1, 1, 1, tonalOffset), a);
  if (f.fade != 0) {
    final lift = 0.18 * f.fade.clamp(0.0, 1.0);
    final s = 1 - lift;
    a = _after(_diag(s, s, s, lift), a);
  }
  return a;
}

/// 4x5 matrix for Flutter's `ColorFilter.matrix` (offsets in 0..255).
List<double> gradeMatrix(EditIrFilter f) {
  final a = gradeAffine(f);
  return [
    for (var r = 0; r < 3; r++) ...[a[r * 4], a[r * 4 + 1], a[r * 4 + 2], 0, a[r * 4 + 3] * 255],
    0, 0, 0, 1, 0,
  ];
}
