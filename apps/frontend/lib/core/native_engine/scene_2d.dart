import 'dart:math' as math;
import 'dart:ui';

/// Pure mathematical easing & spring curve evaluators mirroring
/// `packages/video-contracts/src/scene2d.schema.ts` and Kotlin `Scene2DOverlay.kt`.
double evalSpring2D(double tNorm, {double stiffness = 220, double damping = 20}) {
  final t = tNorm.clamp(0.0, 1.0);
  if (t <= 0) return 0;
  if (t >= 1) return 1;
  final omega = math.sqrt(math.max(1.0, stiffness));
  final zeta = (damping / (2.0 * omega)).clamp(0.25, 1.5);
  final wd = omega * math.sqrt(math.max(0.01, 1.0 - zeta * zeta));
  final scaledT = t * 0.72;
  double evalAt(double s) =>
      1.0 -
      math.exp(-zeta * omega * s) *
          (math.cos(wd * s) + ((zeta * omega) / wd) * math.sin(wd * s));
  final endVal = evalAt(0.72);
  return endVal != 0 ? evalAt(scaledT) / endVal : evalAt(scaledT);
}

double evalEasing2D(double tRaw, String curve) {
  final t = tRaw.clamp(0.0, 1.0);
  switch (curve) {
    case 'linear':
      return t;
    case 'easeInQuad':
      return t * t;
    case 'easeInOutCubic':
      return t < 0.5
          ? 4 * t * t * t
          : 1 - math.pow(-2 * t + 2, 3).toDouble() / 2;
    case 'easeOutBack':
      const c1 = 1.70158;
      const c3 = c1 + 1;
      return 1 +
          c3 * math.pow(t - 1, 3).toDouble() +
          c1 * math.pow(t - 1, 2).toDouble();
    case 'spring':
      return evalSpring2D(t);
    case 'easeOutCubic':
    default:
      final u = 1.0 - t;
      return 1.0 - u * u * u;
  }
}

Color? parseCssColor2D(Object? raw) {
  if (raw is! String) return null;
  final s = raw.trim();
  if (s.startsWith('#')) {
    final hex = s.substring(1);
    if (hex.length == 6) {
      final v = int.tryParse('FF$hex', radix: 16);
      if (v != null) return Color(v);
    } else if (hex.length == 8) {
      // #RRGGBBAA -> 0xAARRGGBB
      final rgb = int.tryParse(hex.substring(0, 6), radix: 16);
      final a = int.tryParse(hex.substring(6, 8), radix: 16);
      if (rgb != null && a != null) return Color((a << 24) | rgb);
    }
  } else if (s.startsWith('rgba(') || s.startsWith('rgb(')) {
    final inner = s.substring(s.indexOf('(') + 1, s.lastIndexOf(')'));
    final parts = inner.split(',').map((p) => p.trim()).toList();
    if (parts.length >= 3) {
      final r = (double.tryParse(parts[0]) ?? 0).round().clamp(0, 255);
      final g = (double.tryParse(parts[1]) ?? 0).round().clamp(0, 255);
      final b = (double.tryParse(parts[2]) ?? 0).round().clamp(0, 255);
      final a = parts.length >= 4
          ? ((double.tryParse(parts[3]) ?? 1.0).clamp(0.0, 1.0) * 255).round()
          : 255;
      return Color.fromARGB(a, r, g, b);
    }
  }
  return null;
}

class Keyframe2D {
  const Keyframe2D({
    required this.atMs,
    this.x,
    this.y,
    this.scaleX,
    this.scaleY,
    this.rotationDeg,
    this.opacity,
    this.progress,
    this.easing = 'easeOutCubic',
  });

  final int atMs;
  final double? x, y, scaleX, scaleY, rotationDeg, opacity, progress;
  final String easing;

  factory Keyframe2D.fromJson(Map<String, dynamic> j) => Keyframe2D(
        atMs: (j['atMs'] as num?)?.toInt() ?? 0,
        x: (j['x'] as num?)?.toDouble(),
        y: (j['y'] as num?)?.toDouble(),
        scaleX: (j['scaleX'] as num?)?.toDouble(),
        scaleY: (j['scaleY'] as num?)?.toDouble(),
        rotationDeg: (j['rotationDeg'] as num?)?.toDouble(),
        opacity: (j['opacity'] as num?)?.toDouble(),
        progress: (j['progress'] as num?)?.toDouble(),
        easing: (j['easing'] as String?) ?? 'easeOutCubic',
      );

  Map<String, dynamic> toJson() => {
        'atMs': atMs,
        if (x != null) 'x': x,
        if (y != null) 'y': y,
        if (scaleX != null) 'scaleX': scaleX,
        if (scaleY != null) 'scaleY': scaleY,
        if (rotationDeg != null) 'rotationDeg': rotationDeg,
        if (opacity != null) 'opacity': opacity,
        if (progress != null) 'progress': progress,
        'easing': easing,
      };
}

class ChartBarItem2D {
  const ChartBarItem2D({
    required this.label,
    required this.value,
    this.displayValue,
    this.highlight = false,
  });

  final String label;
  final double value;
  final String? displayValue;
  final bool highlight;

  factory ChartBarItem2D.fromJson(Map<String, dynamic> j) => ChartBarItem2D(
        label: (j['label'] as String?) ?? '',
        value: (j['value'] as num?)?.toDouble() ?? 0,
        displayValue: j['displayValue'] as String?,
        highlight: j['highlight'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
        'label': label,
        'value': value,
        if (displayValue != null) 'displayValue': displayValue,
        if (highlight) 'highlight': true,
      };
}

class ChecklistRow2D {
  const ChecklistRow2D({
    required this.label,
    this.detail,
    this.checked = true,
    this.atMs,
    this.highlight = false,
  });

  final String label;
  final String? detail;
  final bool checked;
  final int? atMs;
  final bool highlight;

  factory ChecklistRow2D.fromJson(Map<String, dynamic> j) => ChecklistRow2D(
        label: (j['label'] as String?) ?? '',
        detail: j['detail'] as String?,
        checked: j['checked'] as bool? ?? true,
        atMs: (j['atMs'] as num?)?.toInt(),
        highlight: j['highlight'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
        'label': label,
        if (detail != null) 'detail': detail,
        'checked': checked,
        if (atMs != null) 'atMs': atMs,
        if (highlight) 'highlight': true,
      };
}

class Node2DPose {
  const Node2DPose({
    required this.visible,
    required this.x,
    required this.y,
    required this.scaleX,
    required this.scaleY,
    required this.rotationDeg,
    required this.opacity,
    required this.progress,
  });

  final bool visible;
  final double x, y, scaleX, scaleY, rotationDeg, opacity, progress;
}

class Node2D {
  const Node2D({
    required this.id,
    required this.type,
    this.x = 0.5,
    this.y = 0.5,
    this.width = 0.8,
    this.height = 0.18,
    this.scaleX = 1,
    this.scaleY = 1,
    this.rotationDeg = 0,
    this.opacity = 1,
    this.startMs = 0,
    this.endMs,
    this.enter = 'easeOutCubic',
    this.enterDurationMs = 360,
    this.enterOffsetY = 0.03,
    this.keyframes = const [],
    this.fill,
    this.stroke,
    this.strokeWidthPx = 0,
    this.radiusPx = 0,
    this.shadowBlurPx = 0,
    this.shadowColor,
    this.pathData,
    this.viewBoxWidth = 100,
    this.viewBoxHeight = 100,
    this.sweepAngleDeg = 270,
    this.drawProgress = 1,
    this.x2,
    this.y2,
    this.text,
    this.subtext,
    this.fontFamily = 'Inter',
    this.fontWeight = 700,
    this.fontSizePx = 44,
    this.align = 'center',
    this.textColor,
    this.accentColor,
    this.fromValue,
    this.toValue,
    this.prefix,
    this.suffix,
    this.decimals = 0,
    this.items = const [],
    this.points = const [],
    this.rows = const [],
    this.barsCount = 20,
    this.kicker,
    this.children = const [],
    this.raw = const {},
  });

  final String id, type;
  final double x, y, width, height, scaleX, scaleY, rotationDeg, opacity;
  final int startMs;
  final int? endMs;
  final String enter;
  final int enterDurationMs;
  final double enterOffsetY;
  final List<Keyframe2D> keyframes;
  final String? fill, stroke, shadowColor, pathData, text, subtext, fontFamily, align, textColor, accentColor, prefix, suffix, kicker;
  final double strokeWidthPx, radiusPx, shadowBlurPx, viewBoxWidth, viewBoxHeight, sweepAngleDeg, drawProgress;
  final double? x2, y2, fromValue, toValue;
  final int fontWeight, decimals, barsCount;
  final double fontSizePx;
  final List<ChartBarItem2D> items;
  final List<double> points;
  final List<ChecklistRow2D> rows;
  final List<Node2D> children;
  final Map<String, dynamic> raw;

  factory Node2D.fromJson(Map<String, dynamic> j) => Node2D(
        id: (j['id'] as String?) ?? 'n',
        type: (j['type'] as String?) ?? 'rect',
        x: (j['x'] as num?)?.toDouble() ?? 0.5,
        y: (j['y'] as num?)?.toDouble() ?? 0.5,
        width: (j['width'] as num?)?.toDouble() ?? 0.8,
        height: (j['height'] as num?)?.toDouble() ?? 0.18,
        scaleX: (j['scaleX'] as num?)?.toDouble() ?? 1,
        scaleY: (j['scaleY'] as num?)?.toDouble() ?? 1,
        rotationDeg: (j['rotationDeg'] as num?)?.toDouble() ?? 0,
        opacity: (j['opacity'] as num?)?.toDouble() ?? 1,
        startMs: (j['startMs'] as num?)?.toInt() ?? 0,
        endMs: (j['endMs'] as num?)?.toInt(),
        enter: (j['enter'] as String?) ?? 'easeOutCubic',
        enterDurationMs: (j['enterDurationMs'] as num?)?.toInt() ?? 360,
        enterOffsetY: (j['enterOffsetY'] as num?)?.toDouble() ?? 0.03,
        keyframes: [
          for (final k in (j['keyframes'] as List?) ?? const [])
            if (k is Map) Keyframe2D.fromJson(k.cast<String, dynamic>()),
        ],
        fill: j['fill'] as String?,
        stroke: j['stroke'] as String?,
        strokeWidthPx: (j['strokeWidthPx'] as num?)?.toDouble() ?? 0,
        radiusPx: (j['radiusPx'] as num?)?.toDouble() ?? 0,
        shadowBlurPx: (j['shadowBlurPx'] as num?)?.toDouble() ?? 0,
        shadowColor: j['shadowColor'] as String?,
        pathData: j['pathData'] as String?,
        viewBoxWidth: (j['viewBoxWidth'] as num?)?.toDouble() ?? 100,
        viewBoxHeight: (j['viewBoxHeight'] as num?)?.toDouble() ?? 100,
        sweepAngleDeg: (j['sweepAngleDeg'] as num?)?.toDouble() ?? 270,
        drawProgress: (j['drawProgress'] as num?)?.toDouble() ?? 1,
        x2: (j['x2'] as num?)?.toDouble(),
        y2: (j['y2'] as num?)?.toDouble(),
        text: j['text'] as String?,
        subtext: j['subtext'] as String?,
        fontFamily: (j['fontFamily'] as String?) ?? 'Inter',
        fontWeight: (j['fontWeight'] as num?)?.toInt() ?? 700,
        fontSizePx: (j['fontSizePx'] as num?)?.toDouble() ?? 44,
        align: (j['align'] as String?) ?? 'center',
        textColor: j['textColor'] as String?,
        accentColor: j['accentColor'] as String?,
        fromValue: (j['fromValue'] as num?)?.toDouble(),
        toValue: (j['toValue'] as num?)?.toDouble(),
        prefix: j['prefix'] as String?,
        suffix: j['suffix'] as String?,
        decimals: (j['decimals'] as num?)?.toInt() ?? 0,
        items: [
          for (final item in (j['items'] as List?) ?? const [])
            if (item is Map) ChartBarItem2D.fromJson(item.cast<String, dynamic>()),
        ],
        points: [
          for (final p in (j['points'] as List?) ?? const [])
            if (p is num) p.toDouble(),
        ],
        rows: [
          for (final r in (j['rows'] as List?) ?? const [])
            if (r is Map) ChecklistRow2D.fromJson(r.cast<String, dynamic>()),
        ],
        barsCount: (j['barsCount'] as num?)?.toInt() ?? 20,
        kicker: j['kicker'] as String?,
        children: [
          for (final c in (j['children'] as List?) ?? const [])
            if (c is Map) Node2D.fromJson(c.cast<String, dynamic>()),
        ],
        raw: j,
      );

  Map<String, dynamic> toJson() => raw.isNotEmpty
      ? raw
      : {
          'id': id,
          'type': type,
          'x': x,
          'y': y,
          'width': width,
          'height': height,
          'scaleX': scaleX,
          'scaleY': scaleY,
          'rotationDeg': rotationDeg,
          'opacity': opacity,
          'startMs': startMs,
          if (endMs != null) 'endMs': endMs,
          'enter': enter,
          'enterDurationMs': enterDurationMs,
          'enterOffsetY': enterOffsetY,
          if (keyframes.isNotEmpty) 'keyframes': keyframes.map((k) => k.toJson()).toList(),
          if (fill != null) 'fill': fill,
          if (stroke != null) 'stroke': stroke,
          'strokeWidthPx': strokeWidthPx,
          'radiusPx': radiusPx,
          if (shadowBlurPx > 0) 'shadowBlurPx': shadowBlurPx,
          if (shadowColor != null) 'shadowColor': shadowColor,
          if (pathData != null) 'pathData': pathData,
          if (viewBoxWidth != 100) 'viewBoxWidth': viewBoxWidth,
          if (viewBoxHeight != 100) 'viewBoxHeight': viewBoxHeight,
          if (sweepAngleDeg != 270) 'sweepAngleDeg': sweepAngleDeg,
          if (drawProgress != 1) 'drawProgress': drawProgress,
          if (x2 != null) 'x2': x2,
          if (y2 != null) 'y2': y2,
          if (text != null) 'text': text,
          if (subtext != null) 'subtext': subtext,
          'fontFamily': fontFamily,
          'fontWeight': fontWeight,
          'fontSizePx': fontSizePx,
          'align': align,
          if (textColor != null) 'textColor': textColor,
          if (accentColor != null) 'accentColor': accentColor,
          if (fromValue != null) 'fromValue': fromValue,
          if (toValue != null) 'toValue': toValue,
          if (prefix != null) 'prefix': prefix,
          if (suffix != null) 'suffix': suffix,
          if (decimals > 0) 'decimals': decimals,
          if (items.isNotEmpty) 'items': items.map((i) => i.toJson()).toList(),
          if (points.isNotEmpty) 'points': points,
          if (rows.isNotEmpty) 'rows': rows.map((r) => r.toJson()).toList(),
          if (barsCount != 20) 'barsCount': barsCount,
          if (kicker != null) 'kicker': kicker,
          if (children.isNotEmpty) 'children': children.map((c) => c.toJson()).toList(),
        };

  Node2DPose poseAt(int sceneRelMs, int sceneDurationMs) {
    final nEnd = endMs ?? sceneDurationMs;
    if (sceneRelMs < startMs || sceneRelMs >= nEnd) {
      return Node2DPose(
        visible: false,
        x: x,
        y: y,
        scaleX: scaleX,
        scaleY: scaleY,
        rotationDeg: rotationDeg,
        opacity: 0,
        progress: 0,
      );
    }
    final localMs = sceneRelMs - startMs;
    final enterDur = math.max(1, enterDurationMs);
    final rawEnter = (localMs / enterDur).clamp(0.0, 1.0);
    final eEnter = evalEasing2D(rawEnter, enter);

    double interp(double base, double? Function(Keyframe2D) pick) {
      final ks = keyframes.where((k) => pick(k) != null).toList()
        ..sort((a, b) => a.atMs.compareTo(b.atMs));
      if (ks.isEmpty) return base;
      if (localMs <= ks.first.atMs) return pick(ks.first)!;
      if (localMs >= ks.last.atMs) return pick(ks.last)!;
      for (var i = 0; i < ks.length - 1; i++) {
        final a = ks[i], b = ks[i + 1];
        if (localMs >= a.atMs && localMs <= b.atMs) {
          final span = math.max(1, b.atMs - a.atMs);
          final eased = evalEasing2D((localMs - a.atMs) / span, b.easing);
          final va = pick(a)!, vb = pick(b)!;
          return va + (vb - va) * eased;
        }
      }
      return base;
    }

    final baseY = interp(y, (k) => k.y);
    final enterDy = (1.0 - eEnter) * enterOffsetY;
    final baseOp = interp(opacity, (k) => k.opacity);
    final fadeAlpha = (rawEnter * 1.35).clamp(0.0, 1.0);

    return Node2DPose(
      visible: true,
      x: interp(x, (k) => k.x),
      y: baseY + enterDy,
      scaleX: interp(scaleX, (k) => k.scaleX) * (0.94 + 0.06 * eEnter),
      scaleY: interp(scaleY, (k) => k.scaleY) * (0.94 + 0.06 * eEnter),
      rotationDeg: interp(rotationDeg, (k) => k.rotationDeg),
      opacity: (baseOp * fadeAlpha).clamp(0.0, 1.0),
      progress: interp(eEnter, (k) => k.progress),
    );
  }
}

class Backdrop2D {
  const Backdrop2D({
    this.mode = 'transparent',
    this.primaryColor = '#09090B',
    this.secondaryColor,
    this.accentColor,
    this.glowX = 0.5,
    this.glowY = 0.22,
    this.glowRadius = 0.65,
    this.gridSpacingPx = 48,
    this.gridOpacity = 0.08,
  });

  final String mode, primaryColor;
  final String? secondaryColor, accentColor;
  final double glowX, glowY, glowRadius, gridSpacingPx, gridOpacity;

  factory Backdrop2D.fromJson(Map<String, dynamic> j) => Backdrop2D(
        mode: (j['mode'] as String?) ?? 'transparent',
        primaryColor: (j['primaryColor'] as String?) ?? '#09090B',
        secondaryColor: j['secondaryColor'] as String?,
        accentColor: j['accentColor'] as String?,
        glowX: (j['glowX'] as num?)?.toDouble() ?? 0.5,
        glowY: (j['glowY'] as num?)?.toDouble() ?? 0.22,
        glowRadius: (j['glowRadius'] as num?)?.toDouble() ?? 0.65,
        gridSpacingPx: (j['gridSpacingPx'] as num?)?.toDouble() ?? 48,
        gridOpacity: (j['gridOpacity'] as num?)?.toDouble() ?? 0.08,
      );

  Map<String, dynamic> toJson() => {
        'mode': mode,
        'primaryColor': primaryColor,
        if (secondaryColor != null) 'secondaryColor': secondaryColor,
        if (accentColor != null) 'accentColor': accentColor,
        'glowX': glowX,
        'glowY': glowY,
        'glowRadius': glowRadius,
        'gridSpacingPx': gridSpacingPx,
        'gridOpacity': gridOpacity,
      };
}

class VideoSlot2D {
  const VideoSlot2D({
    this.layout = 'fullscreen',
    this.splitRatio = 0.42,
    this.dividerColor,
    this.dividerWave = true,
    this.borderRadiusPx = 24,
    this.borderColor,
    this.borderWidthPx = 2,
  });

  final String layout;
  final double splitRatio, borderRadiusPx, borderWidthPx;
  final String? dividerColor, borderColor;
  final bool dividerWave;

  factory VideoSlot2D.fromJson(Map<String, dynamic> j) => VideoSlot2D(
        layout: (j['layout'] as String?) ?? 'fullscreen',
        splitRatio: (j['splitRatio'] as num?)?.toDouble() ?? 0.42,
        dividerColor: j['dividerColor'] as String?,
        dividerWave: j['dividerWave'] as bool? ?? true,
        borderRadiusPx: (j['borderRadiusPx'] as num?)?.toDouble() ?? 24,
        borderColor: j['borderColor'] as String?,
        borderWidthPx: (j['borderWidthPx'] as num?)?.toDouble() ?? 2,
      );

  Map<String, dynamic> toJson() => {
        'layout': layout,
        'splitRatio': splitRatio,
        if (dividerColor != null) 'dividerColor': dividerColor,
        'dividerWave': dividerWave,
        'borderRadiusPx': borderRadiusPx,
        if (borderColor != null) 'borderColor': borderColor,
        'borderWidthPx': borderWidthPx,
      };
}

class Scene2D {
  const Scene2D({
    required this.id,
    required this.startMs,
    required this.endMs,
    this.templateId,
    this.role = 'custom',
    this.backdrop = const Backdrop2D(),
    this.videoSlot,
    this.nodes = const [],
    this.safeZoneAvoidFace = true,
    this.enter,
    this.exit,
  });

  final String id, role;
  final int startMs, endMs;
  final String? templateId;
  final Backdrop2D backdrop;
  final VideoSlot2D? videoSlot;
  final List<Node2D> nodes;
  final bool safeZoneAvoidFace;
  final Map<String, dynamic>? enter, exit;

  factory Scene2D.fromJson(Map<String, dynamic> j) => Scene2D(
        id: (j['id'] as String?) ?? 'scene',
        startMs: (j['startMs'] as num?)?.toInt() ?? 0,
        endMs: (j['endMs'] as num?)?.toInt() ?? 3000,
        templateId: j['templateId'] as String?,
        role: (j['role'] as String?) ?? 'custom',
        backdrop: j['backdrop'] is Map
            ? Backdrop2D.fromJson((j['backdrop'] as Map).cast<String, dynamic>())
            : const Backdrop2D(),
        videoSlot: j['videoSlot'] is Map
            ? VideoSlot2D.fromJson((j['videoSlot'] as Map).cast<String, dynamic>())
            : null,
        nodes: [
          for (final n in (j['nodes'] as List?) ?? const [])
            if (n is Map) Node2D.fromJson(n.cast<String, dynamic>()),
        ],
        safeZoneAvoidFace: j['safeZoneAvoidFace'] as bool? ?? true,
        enter: j['enter'] is Map ? (j['enter'] as Map).cast<String, dynamic>() : null,
        exit: j['exit'] is Map ? (j['exit'] as Map).cast<String, dynamic>() : null,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'startMs': startMs,
        'endMs': endMs,
        if (templateId != null) 'templateId': templateId,
        'role': role,
        'backdrop': backdrop.toJson(),
        if (videoSlot != null) 'videoSlot': videoSlot!.toJson(),
        'nodes': nodes.map((n) => n.toJson()).toList(),
        'safeZoneAvoidFace': safeZoneAvoidFace,
        if (enter != null) 'enter': enter,
        if (exit != null) 'exit': exit,
      };
}
