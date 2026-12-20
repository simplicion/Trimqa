import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/native_engine/scene_2d.dart';

/// 60 FPS deterministic Dart painter mirroring `Scene2DOverlay.kt`.
class Scene2DPainter extends CustomPainter {
  const Scene2DPainter({
    required this.scenes,
    required this.tMs,
    required this.canvasWidth,
  });

  final List<Scene2D> scenes;
  final int tMs;
  final int canvasWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (scenes.isEmpty || size.width <= 0 || size.height <= 0) return;
    Scene2D? active;
    for (final s in scenes) {
      if (tMs >= s.startMs && tMs < s.endMs) {
        active = s;
        break;
      }
    }
    if (active == null) return;

    final sceneRelMs = tMs - active.startMs;
    final sceneDur = math.max(1, active.endMs - active.startMs);
    final scalePx = size.width / (canvasWidth > 0 ? canvasWidth.toDouble() : 1080.0);

    _drawBackdrop(canvas, size, active, scalePx);
    _drawSplitWave(canvas, size, active, scalePx);

    for (final node in active.nodes) {
      _drawNode(canvas, size, scalePx, node, sceneRelMs, sceneDur);
    }
  }

  void _drawBackdrop(Canvas canvas, Size size, Scene2D sc, double scalePx) {
    final bd = sc.backdrop;
    if (bd.mode == 'transparent') return;
    final layout = sc.videoSlot?.layout;
    final isSplitBottom = layout == 'split_bottom';
    final isSplitTop = layout == 'split_top';
    final ratio = sc.videoSlot?.splitRatio ?? 0.42;

    canvas.save();
    if (isSplitBottom) {
      canvas.clipRect(Rect.fromLTWH(0, 0, size.width, size.height * ratio));
    } else if (isSplitTop) {
      canvas.clipRect(Rect.fromLTWH(0, size.height * ratio, size.width, size.height * (1 - ratio)));
    }

    final primary = parseCssColor2D(bd.primaryColor) ?? const Color(0xFF09090B);
    final fullRect = Offset.zero & size;
    final paint = Paint()..color = primary;
    canvas.drawRect(fullRect, paint);

    if (bd.mode == 'linearGradient') {
      final secondary = parseCssColor2D(bd.secondaryColor) ?? primary;
      paint.shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, size.height),
        [primary, secondary],
      );
      canvas.drawRect(fullRect, paint);
      paint.shader = null;
    } else if (bd.mode == 'radialGlow') {
      final accent = parseCssColor2D(bd.accentColor) ??
          parseCssColor2D(bd.secondaryColor) ??
          const Color(0xFFE86A33);
      paint.shader = ui.Gradient.radial(
        Offset(size.width * bd.glowX, size.height * bd.glowY),
        size.width * bd.glowRadius,
        [accent.withValues(alpha: 0.22), Colors.transparent],
      );
      canvas.drawRect(fullRect, paint);
      paint.shader = null;
    } else if (bd.mode == 'dotGrid') {
      final step = math.max(16.0, bd.gridSpacingPx * scalePx);
      final accent = (parseCssColor2D(bd.accentColor) ?? Colors.white)
          .withValues(alpha: bd.gridOpacity.clamp(0.03, 1.0));
      final dotPaint = Paint()..color = accent;
      for (var gx = step; gx < size.width; gx += step) {
        for (var gy = step; gy < size.height; gy += step) {
          canvas.drawCircle(Offset(gx, gy), 1.8 * scalePx, dotPaint);
        }
      }
    } else if (bd.mode == 'lineGrid') {
      final step = math.max(20.0, bd.gridSpacingPx * scalePx);
      final accent = (parseCssColor2D(bd.accentColor) ?? Colors.white)
          .withValues(alpha: bd.gridOpacity.clamp(0.03, 1.0));
      final linePaint = Paint()
        ..color = accent
        ..strokeWidth = math.max(1.0, 1.0 * scalePx);
      for (var gx = step; gx < size.width; gx += step) {
        canvas.drawLine(Offset(gx, 0), Offset(gx, size.height), linePaint);
      }
      for (var gy = step; gy < size.height; gy += step) {
        canvas.drawLine(Offset(0, gy), Offset(size.width, gy), linePaint);
      }
    }
    canvas.restore();
  }

  void _drawSplitWave(Canvas canvas, Size size, Scene2D sc, double scalePx) {
    final slot = sc.videoSlot;
    if (slot == null) return;
    if (slot.layout != 'split_bottom' && slot.layout != 'split_top') return;
    final y = size.height * slot.splitRatio;
    final path = Path()..moveTo(0, y);
    if (slot.dividerWave) {
      path.cubicTo(
        size.width * 0.25,
        y - 16 * scalePx,
        size.width * 0.65,
        y + 16 * scalePx,
        size.width,
        y,
      );
    } else {
      path.lineTo(size.width, y);
    }
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5 * scalePx
      ..strokeCap = StrokeCap.round
      ..color = parseCssColor2D(slot.dividerColor) ?? Colors.white;
    canvas.drawPath(path, paint);
  }

  void _drawNode(
    Canvas canvas,
    Size size,
    double scalePx,
    Node2D node,
    int sceneRelMs,
    int sceneDurMs,
  ) {
    final pose = node.poseAt(sceneRelMs, sceneDurMs);
    if (!pose.visible || pose.opacity <= 0.01) return;

    final cx = pose.x * size.width;
    final cy = pose.y * size.height;
    final bw = node.width * size.width;
    final bh = node.height * size.height;
    final localMs = sceneRelMs - node.startMs;
    final alpha = pose.opacity;

    canvas.save();
    canvas.translate(cx, cy);
    if (pose.rotationDeg != 0) {
      canvas.rotate(pose.rotationDeg * math.pi / 180.0);
    }
    if (pose.scaleX != 1 || pose.scaleY != 1) {
      canvas.scale(pose.scaleX, pose.scaleY);
    }

    final fillCol = parseCssColor2D(node.fill)?.withValues(alpha: alpha);
    final strokeCol = parseCssColor2D(node.stroke)?.withValues(alpha: alpha);
    final textCol = (parseCssColor2D(node.textColor) ?? Colors.white).withValues(alpha: alpha);
    final accentCol = (parseCssColor2D(node.accentColor) ?? const Color(0xFF3B82F6)).withValues(alpha: alpha);

    switch (node.type) {
      case 'group':
        for (final kid in node.children) {
          _drawNode(canvas, size, scalePx, kid, sceneRelMs, sceneDurMs);
        }
        break;
      case 'rect':
      case 'card':
        final rr = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: bw, height: bh),
          Radius.circular(node.radiusPx * scalePx),
        );
        if (fillCol != null) {
          if (node.shadowBlurPx > 0) {
            final shadowPaint = Paint()
              ..color = (parseCssColor2D(node.shadowColor) ?? Colors.black38).withValues(alpha: alpha * 0.45)
              ..maskFilter = MaskFilter.blur(BlurStyle.normal, node.shadowBlurPx * scalePx * 0.5);
            canvas.drawRRect(rr.shift(Offset(0, 6 * scalePx)), shadowPaint);
          }
          canvas.drawRRect(rr, Paint()..color = fillCol);
        }
        if (strokeCol != null && node.strokeWidthPx > 0) {
          canvas.drawRRect(
            rr,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = node.strokeWidthPx * scalePx
              ..color = strokeCol,
          );
        }
        break;
      case 'pillBadge':
        final rad = node.radiusPx > 0 ? math.min(bh / 2, node.radiusPx * scalePx) : 0.0;
        final rr = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: bw, height: bh),
          Radius.circular(rad),
        );
        canvas.drawRRect(rr, Paint()..color = fillCol ?? const Color(0xFF18181B).withValues(alpha: alpha));
        if (strokeCol != null && node.strokeWidthPx > 0) {
          canvas.drawRRect(
            rr,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = node.strokeWidthPx * scalePx
              ..color = strokeCol,
          );
        }
        if (node.text != null) {
          _paintSingleLine(canvas, node.text!, node, scalePx, textCol);
        }
        break;
      case 'circle':
      case 'ring':
      case 'arc':
        final r = math.min(bw, bh) / 2;
        if (node.type == 'circle') {
          if (fillCol != null) canvas.drawCircle(Offset.zero, r, Paint()..color = fillCol);
          if (strokeCol != null && node.strokeWidthPx > 0) {
            canvas.drawCircle(
              Offset.zero,
              r,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = node.strokeWidthPx * scalePx
                ..color = strokeCol,
            );
          }
        } else {
          final sweepDeg = (node.type == 'ring' ? 360.0 : node.sweepAngleDeg) * pose.progress;
          canvas.drawArc(
            Rect.fromCircle(center: Offset.zero, radius: r),
            -math.pi / 2,
            sweepDeg * math.pi / 180.0,
            false,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeWidth = math.max(4 * scalePx, node.strokeWidthPx * scalePx)
              ..color = strokeCol ?? accentCol,
          );
        }
        break;
      case 'svgPath':
        if (node.pathData != null && node.pathData!.isNotEmpty) {
          final rawPath = _parseSvgPath(node.pathData!);
          final m = Matrix4.identity()
            ..translateByDouble(-bw / 2, -bh / 2, 0.0, 1.0)
            ..scaleByDouble(bw / math.max(1.0, node.viewBoxWidth), bh / math.max(1.0, node.viewBoxHeight), 1.0, 1.0);
          final scaled = rawPath.transform(m.storage);
          if (fillCol != null) {
            canvas.drawPath(scaled, Paint()..color = fillCol);
          }
          if (strokeCol != null || node.strokeWidthPx > 0) {
            final paintStroke = Paint()
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = math.max(2 * scalePx, node.strokeWidthPx * scalePx)
              ..color = strokeCol ?? Colors.white.withValues(alpha: alpha);
            for (final metric in scaled.computeMetrics()) {
              final seg = metric.extractPath(0, metric.length * pose.progress);
              canvas.drawPath(seg, paintStroke);
            }
          }
        }
        break;
      case 'line':
      case 'arrow':
        final tx = ((node.x2 ?? (node.x + node.width)) - node.x) * size.width;
        final ty = ((node.y2 ?? node.y) - node.y) * size.height;
        final ex = tx * pose.progress;
        final ey = ty * pose.progress;
        final linePaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = math.max(3 * scalePx, node.strokeWidthPx * scalePx)
          ..color = strokeCol ?? accentCol;
        canvas.drawLine(Offset.zero, Offset(ex, ey), linePaint);
        if (node.type == 'arrow' && pose.progress > 0.25) {
          final ang = math.atan2(ey, ex);
          final head = 18 * scalePx;
          canvas.drawLine(Offset(ex, ey), Offset(ex - head * math.cos(ang - 0.5), ey - head * math.sin(ang - 0.5)), linePaint);
          canvas.drawLine(Offset(ex, ey), Offset(ex - head * math.cos(ang + 0.5), ey - head * math.sin(ang + 0.5)), linePaint);
        }
        break;
      case 'text':
        if (node.text != null) {
          _paintWrappedText(canvas, node.text!, bw, node, scalePx, textCol);
        }
        break;
      case 'typewriter':
        final rr = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: bw, height: bh),
          Radius.circular(node.radiusPx * scalePx),
        );
        if (fillCol != null) canvas.drawRRect(rr, Paint()..color = fillCol);
        if (strokeCol != null && node.strokeWidthPx > 0) {
          canvas.drawRRect(
            rr,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = node.strokeWidthPx * scalePx
              ..color = strokeCol,
          );
        }
        final full = node.text ?? '';
        final count = (full.length * pose.progress).round().clamp(0, full.length);
        final cursor = count < full.length && (localMs ~/ 250) % 2 == 0 ? '|' : '';
        _paintSingleLine(canvas, '${full.substring(0, count)}$cursor', node, scalePx, textCol);
        break;
      case 'counter':
        final from = node.fromValue ?? 0.0;
        final to = node.toValue ?? 100.0;
        final cur = from + (to - from) * pose.progress;
        final numStr = node.decimals > 0 ? cur.toStringAsFixed(node.decimals) : '${cur.round()}';
        final label = '${node.prefix}$numStr${node.suffix}';
        _paintCounter(canvas, label, node.subtext, node, scalePx, textCol, alpha);
        break;
      case 'barChart':
        _paintBarChart(canvas, bw, bh, scalePx, node, pose.progress, alpha, accentCol, textCol);
        break;
      case 'lineChart':
        _paintLineChart(canvas, bw, bh, scalePx, node, pose.progress, accentCol);
        break;
      case 'checklist':
        _paintChecklist(canvas, bw, bh, scalePx, node, localMs, alpha, fillCol, strokeCol, accentCol, textCol);
        break;
      case 'flowchart':
        _paintFlowchart(canvas, bw, bh, scalePx, node, localMs, alpha, fillCol, strokeCol, accentCol, textCol);
        break;
      case 'cubicWave':
        _paintCubicWave(canvas, bw, bh, scalePx, node, pose.progress, strokeCol ?? accentCol);
        break;
      case 'waveform':
        _paintWaveform(canvas, bw, bh, scalePx, node, localMs, pose.progress, accentCol);
        break;
    }

    canvas.restore();
  }

  void _paintSingleLine(Canvas canvas, String text, Node2D node, double scalePx, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: node.fontSizePx * scalePx,
          fontWeight: _weight(node.fontWeight),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
  }

  void _paintWrappedText(Canvas canvas, String text, double maxW, Node2D node, double scalePx, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: node.fontSizePx * scalePx,
          fontWeight: _weight(node.fontWeight),
          height: 1.15,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: node.align == 'left'
          ? TextAlign.left
          : node.align == 'right'
              ? TextAlign.right
              : TextAlign.center,
    )..layout(maxWidth: math.max(10, maxW));
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
  }

  void _paintCounter(Canvas canvas, String label, String? subtext, Node2D node, double scalePx, Color color, double alpha) {
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: color,
          fontSize: node.fontSizePx * scalePx,
          fontWeight: _weight(node.fontWeight),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final mainY = subtext != null ? -tp.height * 0.65 : -tp.height / 2;
    tp.paint(canvas, Offset(-tp.width / 2, mainY));
    if (subtext != null && subtext.isNotEmpty) {
      final sp = TextPainter(
        text: TextSpan(
          text: subtext,
          style: TextStyle(
            color: color.withValues(alpha: alpha * 0.78),
            fontSize: 24 * scalePx,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      sp.paint(canvas, Offset(-sp.width / 2, mainY + tp.height + 6 * scalePx));
    }
  }

  void _paintBarChart(Canvas canvas, double bw, double bh, double scalePx, Node2D node, double progress, double alpha, Color accentCol, Color textCol) {
    final items = node.items;
    if (items.isEmpty) return;
    final maxVal = items.map((e) => e.value).fold(1.0, math.max);
    final slotW = bw / items.length;
    final barW = slotW * 0.54;
    final topPad = 48 * scalePx;
    final bottomPad = 44 * scalePx;
    final usableH = math.max(24.0, bh - topPad - bottomPad);
    final baseFill = (parseCssColor2D(node.fill) ?? const Color(0xFF334155)).withValues(alpha: alpha);
    final rad = math.min(14 * scalePx, node.radiusPx * scalePx);

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final ratio = (item.value / maxVal).clamp(0.05, 1.0);
      final animH = usableH * ratio * progress;
      final cx = -bw / 2 + slotW * (i + 0.5);
      final bottomY = bh / 2 - bottomPad;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(cx - barW / 2, bottomY - animH, barW, animH),
        Radius.circular(rad),
      );
      canvas.drawRRect(rect, Paint()..color = item.highlight ? accentCol : baseFill);

      final lp = TextPainter(
        text: TextSpan(
          text: item.label,
          style: TextStyle(color: textCol, fontSize: 22 * scalePx, fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      lp.paint(canvas, Offset(cx - lp.width / 2, bottomY + 8 * scalePx));
    }
  }

  void _paintLineChart(Canvas canvas, double bw, double bh, double scalePx, Node2D node, double progress, Color accentCol) {
    final rr = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: bw, height: bh),
      Radius.circular(math.max(10 * scalePx, node.radiusPx * scalePx)),
    );
    final fillCol = parseCssColor2D(node.fill);
    final strokeBox = parseCssColor2D(node.stroke);
    if (fillCol != null) canvas.drawRRect(rr, Paint()..color = fillCol);
    if (strokeBox != null && node.strokeWidthPx > 0) {
      canvas.drawRRect(
        rr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1 * scalePx, node.strokeWidthPx * scalePx)
          ..color = strokeBox,
      );
    }
    final pts = node.points;
    if (pts.length < 2) return;
    final padX = 34 * scalePx;
    final padY = 28 * scalePx;
    final uw = math.max(20.0, bw - padX * 2);
    final uh = math.max(20.0, bh - padY * 2);
    final leftX = -bw / 2 + padX;
    final bottomY = bh / 2 - padY;

    final gridPaint = Paint()
      ..color = (parseCssColor2D(node.textColor) ?? const Color(0xFFA1A1AA)).withValues(alpha: 0.14)
      ..strokeWidth = math.max(1.0, 1.5 * scalePx);
    for (var g = 0; g <= 2; g++) {
      final gy = bottomY - (uh * g / 2);
      canvas.drawLine(Offset(leftX, gy), Offset(leftX + uw, gy), gridPaint);
    }

    final maxV = pts.reduce(math.max);
    final minV = pts.reduce(math.min);
    final span = math.max(1e-3, maxV - minV);
    final path = Path();
    for (var i = 0; i < pts.length; i++) {
      final px = leftX + (i / (pts.length - 1)) * uw;
      final py = bottomY - ((pts[i] - minV) / span) * uh;
      if (i == 0) {
        path.moveTo(px, py);
      } else {
        path.lineTo(px, py);
      }
    }
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(4 * scalePx, node.strokeWidthPx * scalePx)
      ..color = accentCol;
    for (final metric in path.computeMetrics()) {
      final targetLen = metric.length * progress;
      final seg = metric.extractPath(0, targetLen);
      final tangent = metric.getTangentForOffset(targetLen);
      final endPt = tangent?.position ?? Offset(leftX, bottomY);
      final area = Path.from(seg)
        ..lineTo(endPt.dx, bottomY)
        ..lineTo(leftX, bottomY)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(0, bottomY - uh),
            Offset(0, bottomY),
            [accentCol.withValues(alpha: 0.28), accentCol.withValues(alpha: 0)],
          ),
      );
      canvas.drawPath(seg, paint);
      canvas.drawCircle(endPt, 13 * scalePx, Paint()..color = accentCol.withValues(alpha: 0.25));
      canvas.drawCircle(endPt, 6.5 * scalePx, Paint()..color = accentCol);
    }
  }

  void _paintChecklist(
    Canvas canvas,
    double bw,
    double bh,
    double scalePx,
    Node2D node,
    int localMs,
    double alpha,
    Color? fillCol,
    Color? strokeCol,
    Color accentCol,
    Color textCol,
  ) {
    final rr = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: bw, height: bh),
      Radius.circular(node.radiusPx * scalePx),
    );
    if (fillCol != null) canvas.drawRRect(rr, Paint()..color = fillCol);
    if (strokeCol != null && node.strokeWidthPx > 0) {
      canvas.drawRRect(
        rr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = node.strokeWidthPx * scalePx
          ..color = strokeCol,
      );
    }
    final pad = 34 * scalePx;
    var yCursor = -bh / 2 + pad;
    if (node.kicker != null) {
      final kp = TextPainter(
        text: TextSpan(
          text: node.kicker!.toUpperCase(),
          style: TextStyle(color: accentCol, fontSize: 22 * scalePx, fontWeight: FontWeight.w800),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: math.max(20, bw - pad * 2));
      kp.paint(canvas, Offset(-bw / 2 + pad, yCursor));
      yCursor += kp.height + 16 * scalePx;
    }
    final rows = node.rows;
    final rowStep = math.max(48 * scalePx, (bh / 2 - yCursor - pad) / math.max(1, rows.length));
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final trigger = row.atMs ?? (160 + i * 380);
      if (localMs < trigger) continue;
      final anim = evalEasing2D(((localMs - trigger) / 280.0).clamp(0.0, 1.0), 'easeOutBack');
      final dotX = -bw / 2 + pad + 16 * scalePx;
      final dotY = yCursor + 16 * scalePx;
      canvas.drawCircle(Offset(dotX, dotY), 15 * scalePx * anim, Paint()..color = accentCol.withValues(alpha: alpha));

      final tickPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 3.2 * scalePx
        ..color = Colors.white.withValues(alpha: alpha);
      canvas.drawLine(Offset(dotX - 5 * scalePx, dotY), Offset(dotX - 1 * scalePx, dotY + 4 * scalePx), tickPaint);
      canvas.drawLine(Offset(dotX - 1 * scalePx, dotY + 4 * scalePx), Offset(dotX + 6 * scalePx, dotY - 4 * scalePx), tickPaint);

      final rp = TextPainter(
        text: TextSpan(
          text: row.label,
          style: TextStyle(
            color: textCol,
            fontSize: (node.fontSizePx * scalePx).clamp(20 * scalePx, 32 * scalePx),
            fontWeight: row.highlight ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 2,
      )..layout(maxWidth: math.max(20, bw - pad * 2 - 48 * scalePx));
      rp.paint(canvas, Offset(dotX + 30 * scalePx, dotY - rp.height / 2));
      yCursor += rowStep;
    }
  }

  void _paintCubicWave(Canvas canvas, double bw, double bh, double scalePx, Node2D node, double progress, Color strokeCol) {
    const cycles = 3;
    final segW = bw / cycles;
    final amp = math.max(4 * scalePx, bh * 0.45);
    final path = Path()..moveTo(-bw / 2, 0);
    for (var c = 0; c < cycles; c++) {
      final x0 = -bw / 2 + c * segW;
      path.cubicTo(x0 + segW * 0.25, -amp, x0 + segW * 0.75, amp, x0 + segW, 0);
    }
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(3 * scalePx, node.strokeWidthPx * scalePx)
      ..color = strokeCol;
    for (final metric in path.computeMetrics()) {
      canvas.drawPath(metric.extractPath(0, metric.length * progress), paint);
    }
  }

  void _paintFlowchart(
    Canvas canvas,
    double bw,
    double bh,
    double scalePx,
    Node2D node,
    int localMs,
    double alpha,
    Color? fillCol,
    Color? strokeCol,
    Color accentCol,
    Color textCol,
  ) {
    final rows = node.rows;
    if (rows.isEmpty) return;
    final gapY = 24 * scalePx;
    final pad = 14 * scalePx;
    final boxH = math.max(42 * scalePx, (bh - pad * 2 - gapY * math.max(0, rows.length - 1)) / rows.length);
    final boxW = math.max(100 * scalePx, bw - pad * 2);
    final rad = math.max(10 * scalePx, node.radiusPx * scalePx);

    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final trigger = row.atMs ?? (i * 280);
      if (localMs < trigger) continue;
      final anim = evalEasing2D(((localMs - trigger) / 300.0).clamp(0.0, 1.0), 'easeOutBack');
      final ra = (alpha * math.min(1.0, anim * 1.4)).clamp(0.0, 1.0);
      final cy = -bh / 2 + pad + i * (boxH + gapY) + boxH / 2;
      final rr = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(0, cy), width: boxW, height: boxH), Radius.circular(rad));
      canvas.drawRRect(rr, Paint()..color = (fillCol ?? const Color(0xFF18181B)).withValues(alpha: ra));
      canvas.drawRRect(
        rr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(2 * scalePx, node.strokeWidthPx * scalePx)
          ..color = (row.highlight ? accentCol : (strokeCol ?? const Color(0xFF34343B))).withValues(alpha: ra),
      );
      final tp = TextPainter(
        text: TextSpan(
          text: row.label,
          style: TextStyle(
            color: (row.highlight ? accentCol : textCol).withValues(alpha: ra),
            fontSize: (node.fontSizePx * scalePx).clamp(20 * scalePx, 32 * scalePx),
            fontWeight: row.highlight ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        maxLines: 2,
      )..layout(maxWidth: math.max(20, boxW - 28 * scalePx));
      tp.paint(canvas, Offset(-tp.width / 2, cy - tp.height / 2));

      if (i < rows.length - 1) {
        final ay0 = cy + boxH / 2 + 2 * scalePx;
        final ay1 = ay0 + gapY - 6 * scalePx;
        final arrowPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 3 * scalePx
          ..color = accentCol.withValues(alpha: ra);
        canvas.drawLine(Offset(0, ay0), Offset(0, ay1), arrowPaint);
        canvas.drawLine(Offset(0, ay1), Offset(-6 * scalePx, ay1 - 6 * scalePx), arrowPaint);
        canvas.drawLine(Offset(0, ay1), Offset(6 * scalePx, ay1 - 6 * scalePx), arrowPaint);
      }
    }
  }

  void _paintWaveform(Canvas canvas, double bw, double bh, double scalePx, Node2D node, int localMs, double progress, Color accentCol) {
    final n = node.barsCount;
    final gap = bw / (n * 1.8);
    final barW = math.max(3 * scalePx, gap * 0.8);
    final startX = -bw / 2 + barW / 2;
    final tSec = localMs / 1000.0;
    final paint = Paint()..color = accentCol;
    for (var i = 0; i < n; i++) {
      final norm = 0.25 + 0.75 * math.sin(i * 0.55 + tSec * 5.2).abs();
      final hBar = math.max(6 * scalePx, bh * norm * progress);
      final bx = startX + i * ((bw - barW) / math.max(1, n - 1));
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(bx, 0), width: barW, height: hBar), Radius.circular(barW / 2)),
        paint,
      );
    }
  }

  FontWeight _weight(int w) => switch (w) {
        <= 300 => FontWeight.w300,
        <= 400 => FontWeight.w400,
        <= 500 => FontWeight.w500,
        <= 600 => FontWeight.w600,
        <= 700 => FontWeight.w700,
        <= 800 => FontWeight.w800,
        _ => FontWeight.w900,
      };

  static Path _parseSvgPath(String d) {
    final path = Path();
    final tokens = RegExp(r'[a-zA-Z]|-?\d*\.?\d+(?:e[-+]?\d+)?')
        .allMatches(d)
        .map((m) => m.group(0)!)
        .toList();
    var i = 0;
    var cmd = '';
    double cx = 0, cy = 0, sx = 0, sy = 0;
    double numAt(int idx) => double.tryParse(tokens[idx]) ?? 0.0;
    bool hasNum() => i < tokens.length && !RegExp(r'^[a-zA-Z]$').hasMatch(tokens[i]);

    while (i < tokens.length) {
      if (RegExp(r'^[a-zA-Z]$').hasMatch(tokens[i])) {
        cmd = tokens[i++];
        if (cmd == 'Z' || cmd == 'z') {
          path.close();
          cx = sx;
          cy = sy;
          continue;
        }
      }
      if (!hasNum()) break;
      switch (cmd) {
        case 'M':
          cx = numAt(i++); cy = numAt(i++);
          sx = cx; sy = cy;
          path.moveTo(cx, cy);
          cmd = 'L';
          break;
        case 'm':
          cx += numAt(i++); cy += numAt(i++);
          sx = cx; sy = cy;
          path.moveTo(cx, cy);
          cmd = 'l';
          break;
        case 'L':
          cx = numAt(i++); cy = numAt(i++);
          path.lineTo(cx, cy);
          break;
        case 'l':
          cx += numAt(i++); cy += numAt(i++);
          path.lineTo(cx, cy);
          break;
        case 'H':
          cx = numAt(i++);
          path.lineTo(cx, cy);
          break;
        case 'h':
          cx += numAt(i++);
          path.lineTo(cx, cy);
          break;
        case 'V':
          cy = numAt(i++);
          path.lineTo(cx, cy);
          break;
        case 'v':
          cy += numAt(i++);
          path.lineTo(cx, cy);
          break;
        case 'C':
          final x1 = numAt(i++), y1 = numAt(i++), x2 = numAt(i++), y2 = numAt(i++);
          cx = numAt(i++); cy = numAt(i++);
          path.cubicTo(x1, y1, x2, y2, cx, cy);
          break;
        case 'c':
          final dx1 = numAt(i++), dy1 = numAt(i++), dx2 = numAt(i++), dy2 = numAt(i++);
          final dx = numAt(i++), dy = numAt(i++);
          path.cubicTo(cx + dx1, cy + dy1, cx + dx2, cy + dy2, cx + dx, cy + dy);
          cx += dx; cy += dy;
          break;
        case 'Q':
          final qx = numAt(i++), qy = numAt(i++);
          cx = numAt(i++); cy = numAt(i++);
          path.quadraticBezierTo(qx, qy, cx, cy);
          break;
        case 'q':
          final dqx = numAt(i++), dqy = numAt(i++);
          final dx = numAt(i++), dy = numAt(i++);
          path.quadraticBezierTo(cx + dqx, cy + dqy, cx + dx, cy + dy);
          cx += dx; cy += dy;
          break;
        default:
          i++;
      }
    }
    return path;
  }

  @override
  bool shouldRepaint(Scene2DPainter old) =>
      old.tMs != tMs || !identical(old.scenes, scenes) || old.canvasWidth != canvasWidth;
}
