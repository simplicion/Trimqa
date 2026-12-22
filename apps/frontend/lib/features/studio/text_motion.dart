import 'dart:math' as math;

/// Kalakar-class text motion engine: independent `In` (enter), `Hold` (loop), and `Out` (exit)
/// animations per caption/text block with paired easing curves.
///
/// Stored in the caption style map (contract `MobileCaptionStyleSchema`):
///   `enter: {type, durationMs}`, `exit: {type, durationMs}`, `loop: {type, periodMs}`.
/// [textMotionAt] is mirrored line for line by `TextMotion.at` in Kotlin (`TextMotion.kt`),
/// so phone preview, motion picker chips, and exported video move identically.
class TextMotion {
  const TextMotion({
    this.opacity = 1,
    this.dx = 0,
    this.dy = 0,
    this.scale = 1,
    this.rotationDeg = 0,
    this.reveal = 1,
    this.skewXDeg = 0,
    this.blurPx = 0,
    this.hueShiftDeg = 0,
    this.weightPulse = 0,
  });

  /// 0..1 multiplier on the text's alpha.
  final double opacity;

  /// Offset as a fraction of the canvas width / height.
  final double dx, dy;
  final double scale;
  final double rotationDeg;

  /// Fraction of characters shown (typewriter / type_on / mask-wipe); 1 = all.
  final double reveal;

  /// Horizontal shear in degrees (glitch / hook / wobble / skew effects).
  final double skewXDeg;

  /// Gaussian blur sigma in logical pixels (blur_rise / soft_focus / blur-in).
  final double blurPx;

  /// Hue rotation in degrees (0..360) for `rainbow` style hold motion.
  final double hueShiftDeg;

  /// -1..1 weight/scale pulse hint for `font_shuffle` hold motion.
  final double weightPulse;

  static const none = TextMotion();
}

/// Complete grouped motion catalogs matching creator expectations with clean, original ids.
const textEnterTypes = [
  'fade',
  'pop',
  'zoom',
  'scale',
  'slide_up',
  'slide_down',
  'slide_left',
  'slide_right',
  'rise_up',
  'rise_down',
  'blur_rise',
  'hook_left',
  'hook_right',
  'punch',
  'slam',
  'wobble',
  'drop',
  'bounce',
  'spin_in',
  'typewriter',
  'type_on',
  'expand',
  'flicker',
  'glitch',
  'soft_focus',
  // Legacy v2 aliases preserved for backwards compatibility:
  'spring-pop',
  'scale-down-in',
  'blur-in',
  'mask-wipe',
];

const textExitTypes = textEnterTypes;

const textLoopTypes = [
  'float',
  'pulse',
  'sway',
  'drift',
  'wave',
  'jitter',
  'shake',
  'jiggle',
  'flicker',
  'rainbow',
  'font_shuffle',
  // Legacy aliases preserved for backwards compatibility:
  'wiggle',
  'bounce',
];

class MotionGroup {
  const MotionGroup(this.label, this.items);
  final String label;
  final List<String> items;
}

/// Grouped `In` / `Out` picker categories (includes `none` option at top).
const textInOutMotionGroups = <MotionGroup>[
  MotionGroup('Basic', ['none', 'fade', 'pop', 'zoom', 'scale']),
  MotionGroup('Slide', ['slide_up', 'slide_down', 'slide_left', 'slide_right', 'rise_up', 'rise_down', 'blur_rise']),
  MotionGroup('Bouncy', ['hook_left', 'hook_right', 'punch', 'slam', 'wobble', 'drop', 'bounce', 'spin_in']),
  MotionGroup('Typing', ['typewriter', 'type_on', 'expand']),
  MotionGroup('Effects', ['flicker', 'glitch', 'soft_focus']),
];

/// Grouped `Hold` picker categories (includes `none` option at top).
const textHoldMotionGroups = <MotionGroup>[
  MotionGroup('Basic', ['none']),
  MotionGroup('Gentle', ['float', 'pulse', 'sway', 'drift', 'wave']),
  MotionGroup('Lively', ['jitter', 'shake', 'jiggle', 'flicker']),
  MotionGroup('Style', ['rainbow', 'font_shuffle']),
];

const textMotionLabels = {
  'none': 'None',
  'fade': 'Fade',
  'pop': 'Pop',
  'zoom': 'Zoom',
  'scale': 'Scale',
  'slide_up': 'Slide Up',
  'slide_down': 'Slide Down',
  'slide_left': 'Slide Left',
  'slide_right': 'Slide Right',
  'rise_up': 'Rise Up',
  'rise_down': 'Rise Down',
  'blur_rise': 'Blur Rise',
  'hook_left': 'Hook Left',
  'hook_right': 'Hook Right',
  'punch': 'Punch',
  'slam': 'Slam',
  'wobble': 'Wobble',
  'drop': 'Drop',
  'bounce': 'Bounce',
  'spin_in': 'Spin In',
  'typewriter': 'Typewriter',
  'type_on': 'Type On',
  'expand': 'Expand',
  'flicker': 'Flicker',
  'glitch': 'Glitch',
  'soft_focus': 'Soft Focus',
  'float': 'Float',
  'pulse': 'Pulse',
  'sway': 'Sway',
  'drift': 'Drift',
  'wave': 'Wave',
  'jitter': 'Jitter',
  'shake': 'Shake',
  'jiggle': 'Jiggle',
  'rainbow': 'Rainbow',
  'font_shuffle': 'Font Shuffle',
  'wiggle': 'Wiggle',
  'spring-pop': 'Spring Pop',
  'scale-down-in': 'Scale Down',
  'blur-in': 'Blur In',
  'mask-wipe': 'Mask Wipe',
};

const _slideY = 0.08;
const _slideX = 0.15;

double _easeOutCubic(double p) => 1 - math.pow(1 - p, 3).toDouble();
double _easeOutQuad(double p) => 1 - (1 - p) * (1 - p);
double _easeOutQuint(double p) => 1 - math.pow(1 - p, 5).toDouble();
double _easeOutExpo(double p) => p >= 1 ? 1.0 : 1 - math.pow(2, -10 * p).toDouble();
double _easeOutCirc(double p) => math.sqrt(math.max(0.0, 1 - math.pow(p - 1, 2)));
double _easeOutSine(double p) => math.sin((p * math.pi) / 2);

double _easeOutBack(double p, [double overshoot = 1.70158]) {
  final c3 = overshoot + 1;
  return 1 + c3 * math.pow(p - 1, 3) + overshoot * math.pow(p - 1, 2);
}

double _easeOutBounce(double x) {
  const n1 = 7.5625;
  const d1 = 2.75;
  if (x < 1 / d1) {
    return n1 * x * x;
  } else if (x < 2 / d1) {
    final t = x - 1.5 / d1;
    return n1 * t * t + 0.75;
  } else if (x < 2.5 / d1) {
    final t = x - 2.25 / d1;
    return n1 * t * t + 0.9375;
  } else {
    final t = x - 2.625 / d1;
    return n1 * t * t + 0.984375;
  }
}

/// Frame-rate independent damped spring easing (matches caption-style-v2.ts easeAt).
double easeSpring(double tSec, {double stiffness = 300.0, double damping = 18.0}) {
  if (tSec <= 0.0) return 0.0;
  final w0 = math.sqrt(stiffness);
  final zeta = damping / (2.0 * w0);
  if (zeta < 1.0) {
    final wd = w0 * math.sqrt(1.0 - zeta * zeta);
    return 1.0 - math.exp(-zeta * w0 * tSec) * (math.cos(wd * tSec) + ((zeta * w0) / wd) * math.sin(wd * tSec));
  } else if ((zeta - 1.0).abs() < 1e-6) {
    return 1.0 - math.exp(-w0 * tSec) * (1.0 + w0 * tSec);
  } else {
    final r1 = -w0 * (zeta - math.sqrt(zeta * zeta - 1.0));
    final r2 = -w0 * (zeta + math.sqrt(zeta * zeta - 1.0));
    return 1.0 - (r2 * math.exp(r1 * tSec) - r1 * math.exp(r2 * tSec)) / (r2 - r1);
  }
}

/// Deterministic pseudo-random wave (-1..1) used identically by Dart and Kotlin for glitch/flicker/jitter.
double _hashWave(double phase) => math.sin(phase * 127.1 + 311.7) * 0.6 + math.cos(phase * 269.5 + 183.3) * 0.4;

({String type, int ms})? _motion(Object? raw, String durKey, List<String> allowed) {
  if (raw is! Map) return null;
  final type = raw['type'];
  final ms = raw[durKey];
  if (type is! String || type == 'none' || !allowed.contains(type) || ms is! num || ms <= 0) return null;
  return (type: type, ms: ms.toInt());
}

/// Motion of a caption shown from [startMs] to [endMs] at timeline time [tMs], from its [style] map.
TextMotion textMotionAt(Map<String, dynamic> style, int startMs, int endMs, int tMs) {
  final enter = _motion(style['enter'], 'durationMs', textEnterTypes);
  final exit = _motion(style['exit'], 'durationMs', textExitTypes);
  final loop = _motion(style['loop'], 'periodMs', textLoopTypes);
  if (enter == null && exit == null && loop == null) return TextMotion.none;

  final length = math.max(1, endMs - startMs);
  final elapsed = (tMs - startMs).clamp(0, length);
  final remaining = (endMs - tMs).clamp(0, length);
  final enterMs = enter == null ? 0 : math.min(enter.ms, length ~/ 2);
  final exitMs = exit == null ? 0 : math.min(exit.ms, length - enterMs);

  var opacity = 1.0, dx = 0.0, dy = 0.0, scale = 1.0, rot = 0.0, reveal = 1.0;
  var skewX = 0.0, blur = 0.0, hue = 0.0, weightPulse = 0.0;

  if (enter != null && enterMs > 0 && elapsed < enterMs) {
    final p = elapsed / enterMs;
    final e = _easeOutCubic(p);
    switch (enter.type) {
      case 'fade':
        opacity *= _easeOutSine(p);
      case 'pop':
        scale *= 0.6 + 0.4 * _easeOutBack(p);
        opacity *= math.min(1.0, p * 2.2);
      case 'zoom':
        scale *= 0.35 + 0.65 * _easeOutCirc(p);
        opacity *= _easeOutQuad(p);
      case 'scale':
        scale *= 0.72 + 0.28 * _easeOutQuint(p);
        opacity *= e;
      case 'spring-pop':
        final spr = easeSpring(elapsed / 1000.0, stiffness: 320.0, damping: 16.0);
        scale *= 0.4 + 0.6 * spr;
        opacity *= math.min(1.0, p * 2.5);
      case 'scale-down-in':
        final spr = easeSpring(elapsed / 1000.0, stiffness: 300.0, damping: 18.0);
        scale *= 1.4 - 0.4 * spr;
        opacity *= e;
      case 'slide_up':
        dy += (1 - _easeOutCirc(p)) * _slideY;
        opacity *= e;
      case 'slide_down':
        dy -= (1 - _easeOutCirc(p)) * _slideY;
        opacity *= e;
      case 'slide_left':
        dx += (1 - _easeOutCirc(p)) * _slideX;
        opacity *= e;
      case 'slide_right':
        dx -= (1 - _easeOutCirc(p)) * _slideX;
        opacity *= e;
      case 'rise_up':
        dy += (1 - e) * 0.14;
        scale *= 0.92 + 0.08 * e;
        opacity *= e;
      case 'rise_down':
        dy -= (1 - e) * 0.14;
        scale *= 0.92 + 0.08 * e;
        opacity *= e;
      case 'blur_rise':
        final b = _easeOutQuad(p);
        dy += (1 - b) * 0.07;
        blur += (1 - b) * 10.0;
        opacity *= b;
      case 'blur-in':
        dy += (1 - e) * _slideY * 0.5;
        blur += (1 - e) * 8.0;
        opacity *= e;
      case 'hook_left':
        final h = _easeOutBack(p, 2.0);
        dx -= (1 - h) * 0.18;
        skewX += (1 - e) * 12.0;
        opacity *= math.min(1.0, p * 2.0);
      case 'hook_right':
        final h = _easeOutBack(p, 2.0);
        dx += (1 - h) * 0.18;
        skewX -= (1 - e) * 12.0;
        opacity *= math.min(1.0, p * 2.0);
      case 'punch':
        final ex = _easeOutExpo(p);
        scale *= 1.65 - 0.65 * ex;
        opacity *= math.min(1.0, p * 3.0);
      case 'slam':
        final ex = _easeOutExpo(p);
        scale *= 2.1 - 1.1 * ex;
        dy -= (1 - ex) * 0.06;
        opacity *= math.min(1.0, p * 4.0);
      case 'wobble':
        final decay = 1 - p;
        rot += math.sin(p * math.pi * 5) * 12.0 * decay;
        scale *= 0.8 + 0.2 * e;
        opacity *= math.min(1.0, p * 2.2);
      case 'drop':
        final b = _easeOutBounce(p);
        dy -= (1 - b) * 0.24;
        opacity *= math.min(1.0, p * 3.0);
      case 'bounce':
        final b = _easeOutBack(p, 2.6);
        scale *= 0.55 + 0.45 * b;
        dy += (1 - b) * 0.06;
        opacity *= math.min(1.0, p * 2.5);
      case 'spin_in':
        final s = _easeOutBack(p, 1.4);
        rot -= (1 - s) * 28.0;
        scale *= 0.65 + 0.35 * s;
        opacity *= _easeOutSine(p);
      case 'typewriter':
      case 'type_on':
        reveal = p;
      case 'expand':
        scale *= 0.25 + 0.75 * _easeOutQuint(p);
        skewX += (1 - e) * -4.0;
        opacity *= e;
      case 'mask-wipe':
        reveal = e;
      case 'flicker':
        final flick = _hashWave((p * 14).floorToDouble());
        opacity *= p > 0.8 ? 1.0 : (flick > -0.15 ? 1.0 : 0.18);
      case 'glitch':
        final decay = 1 - p;
        final step = (p * 10).floorToDouble();
        dx += _hashWave(step) * 0.035 * decay;
        skewX += _hashWave(step + 3.1) * 16.0 * decay;
        opacity *= p < 0.1 ? 0.4 : 1.0;
      case 'soft_focus':
        final s = _easeOutSine(p);
        blur += (1 - s) * 14.0;
        scale *= 1.08 - 0.08 * s;
        opacity *= s;
    }
  }

  if (exit != null && exitMs > 0 && remaining < exitMs) {
    final q = remaining / exitMs;
    final e = _easeOutCubic(q);
    switch (exit.type) {
      case 'fade':
        opacity *= _easeOutSine(q);
      case 'pop':
      case 'spring-pop':
        scale *= 0.6 + 0.4 * e;
        opacity *= e;
      case 'zoom':
        scale *= 0.35 + 0.65 * _easeOutCirc(q);
        opacity *= _easeOutQuad(q);
      case 'scale':
        scale *= 0.75 + 0.25 * _easeOutQuint(q);
        opacity *= e;
      case 'scale-down-in':
        scale *= 1.0 + 0.2 * (1 - e);
        opacity *= e;
      case 'slide_up':
        dy -= (1 - _easeOutCirc(q)) * _slideY;
        opacity *= e;
      case 'slide_down':
        dy += (1 - _easeOutCirc(q)) * _slideY;
        opacity *= e;
      case 'slide_left':
        dx -= (1 - _easeOutCirc(q)) * _slideX;
        opacity *= e;
      case 'slide_right':
        dx += (1 - _easeOutCirc(q)) * _slideX;
        opacity *= e;
      case 'rise_up':
        dy -= (1 - e) * 0.12;
        opacity *= e;
      case 'rise_down':
        dy += (1 - e) * 0.12;
        opacity *= e;
      case 'blur_rise':
      case 'blur-in':
        dy -= (1 - e) * 0.06;
        blur += (1 - e) * 10.0;
        opacity *= e;
      case 'hook_left':
        dx -= (1 - e) * 0.18;
        skewX -= (1 - e) * 10.0;
        opacity *= e;
      case 'hook_right':
        dx += (1 - e) * 0.18;
        skewX += (1 - e) * 10.0;
        opacity *= e;
      case 'punch':
      case 'slam':
        scale *= 1.0 + 0.5 * (1 - _easeOutExpo(q));
        opacity *= e;
      case 'wobble':
        rot += math.sin((1 - q) * math.pi * 4) * 10.0 * (1 - q);
        opacity *= e;
      case 'drop':
        dy += (1 - q) * (1 - q) * 0.20;
        opacity *= e;
      case 'bounce':
        scale *= 0.65 + 0.35 * e;
        dy -= (1 - e) * 0.05;
        opacity *= e;
      case 'spin_in':
        rot += (1 - e) * 24.0;
        scale *= 0.7 + 0.3 * e;
        opacity *= e;
      case 'typewriter':
      case 'type_on':
        reveal = q;
      case 'expand':
        scale *= 0.35 + 0.65 * e;
        opacity *= e;
      case 'mask-wipe':
        reveal = 1 - e;
      case 'flicker':
        opacity *= _hashWave(((1 - q) * 12).floorToDouble()) > 0 ? q : q * 0.25;
      case 'glitch':
        final step = ((1 - q) * 8).floorToDouble();
        dx += _hashWave(step) * 0.03 * (1 - q);
        skewX += _hashWave(step + 2.0) * 14.0 * (1 - q);
        opacity *= e;
      case 'soft_focus':
        blur += (1 - _easeOutSine(q)) * 12.0;
        opacity *= _easeOutSine(q);
    }
  }

  if (loop != null && loop.ms > 0) {
    final phase = (elapsed % loop.ms) / loop.ms;
    final s = math.sin(2 * math.pi * phase);
    final c = math.cos(2 * math.pi * phase);
    switch (loop.type) {
      case 'pulse':
        scale *= 1 + 0.06 * s;
      case 'wiggle':
        rot += 4 * s;
      case 'bounce':
        dy -= 0.02 * s.abs();
      case 'float':
        dy += 0.014 * s;
      case 'sway':
        dx += 0.012 * s;
        rot += 2.2 * c;
      case 'drift':
        dx += 0.018 * s;
        dy += 0.008 * math.sin(4 * math.pi * phase);
      case 'wave':
        dy += 0.012 * s;
        skewX += 3.5 * c;
      case 'jitter':
        final step = (phase * 16).floorToDouble();
        dx += _hashWave(step) * 0.009;
        dy += _hashWave(step + 5.7) * 0.009;
      case 'shake':
        dx += math.sin(2 * math.pi * phase * 6) * 0.016;
      case 'jiggle':
        rot += math.sin(2 * math.pi * phase * 3) * 5.0;
        scale *= 1 + 0.035 * math.cos(2 * math.pi * phase * 3);
      case 'flicker':
        final flick = _hashWave((phase * 12).floorToDouble());
        opacity *= flick > -0.55 ? 1.0 : 0.42;
      case 'rainbow':
        hue = (phase * 360.0) % 360.0;
      case 'font_shuffle':
        weightPulse = math.sin(2 * math.pi * (phase * 4).floorToDouble() / 4);
        scale *= 1 + 0.03 * weightPulse;
        skewX += 3.0 * weightPulse;
    }
  }

  return TextMotion(
    opacity: opacity.clamp(0.0, 1.0),
    dx: dx,
    dy: dy,
    scale: scale,
    rotationDeg: rot,
    reveal: reveal.clamp(0.0, 1.0),
    skewXDeg: skewX,
    blurPx: math.max(0.0, blur),
    hueShiftDeg: hue,
    weightPulse: weightPulse,
  );
}

/// A text's transform (contract style `rotationDeg`, `scale`, `transformKeyframes`; Phase 6.5): clockwise degrees,
/// size multiplier and centre (canvas fractions). Applied around the text centre, on top of [TextMotion].
class TextTransform {
  const TextTransform({required this.rotationDeg, required this.scale, required this.positionX, required this.positionY});
  final double rotationDeg, scale, positionX, positionY;

  @override
  bool operator ==(Object other) =>
      other is TextTransform && other.rotationDeg == rotationDeg && other.scale == scale && other.positionX == positionX && other.positionY == positionY;

  @override
  int get hashCode => Object.hash(rotationDeg, scale, positionX, positionY);

  @override
  String toString() => 'TextTransform(rot $rotationDeg, scale $scale, x $positionX, y $positionY)';
}

double? _num(Object? v) => v is num && v.isFinite ? v.toDouble() : null;

/// Transform of a text shown from [startMs] to [endMs] at timeline [tMs], from its [style] map.
TextTransform textTransformAt(Map<String, dynamic> style, int startMs, int endMs, num tMs) {
  final base = TextTransform(
    rotationDeg: (_num(style['rotationDeg']) ?? 0).clamp(-180.0, 180.0),
    scale: (_num(style['scale']) ?? 1).clamp(0.2, 4.0),
    positionX: _num(style['positionX']) ?? 0.5,
    positionY: _num(style['positionY']) ?? 0.72,
  );
  final raw = style['transformKeyframes'];
  if (raw is! List || raw.isEmpty) return base;
  final maps = raw.take(60).whereType<Map>().toList();
  final ks = [
    for (var n = 0; n < maps.length; n++)
      for (final k in [maps[n]])
        (
          order: n,
          atMs: math.max(0, _num(k['atMs'])?.toInt() ?? 0),
          value: TextTransform(
            rotationDeg: _num(k['rotationDeg'])?.clamp(-720.0, 720.0) ?? base.rotationDeg,
            scale: _num(k['scale'])?.clamp(0.2, 4.0) ?? base.scale,
            positionX: _num(k['positionX'])?.clamp(0.0, 1.0) ?? base.positionX,
            positionY: _num(k['positionY'])?.clamp(0.0, 1.0) ?? base.positionY,
          ),
        ),
  ];
  if (ks.isEmpty) return base;
  ks.sort((a, b) => a.atMs != b.atMs ? a.atMs.compareTo(b.atMs) : a.order.compareTo(b.order));
  final length = math.max(1, endMs - startMs).toDouble();
  final e = (tMs - startMs).toDouble().clamp(0.0, length);
  if (e <= ks.first.atMs) return ks.first.value;
  if (e >= ks.last.atMs) return ks.last.value;
  var i = 1;
  while (ks[i].atMs < e) {
    i++;
  }
  final a = ks[i - 1], b = ks[i];
  final span = (b.atMs - a.atMs).toDouble();
  final p = span <= 0 ? 0.0 : (e - a.atMs) / span;
  double lerp(double x, double y) => x + (y - x) * p;
  return TextTransform(
    rotationDeg: lerp(a.value.rotationDeg, b.value.rotationDeg),
    scale: lerp(a.value.scale, b.value.scale),
    positionX: lerp(a.value.positionX, b.value.positionX),
    positionY: lerp(a.value.positionY, b.value.positionY),
  );
}
