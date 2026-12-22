import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Original, offline-ready procedural vector stickers rendered crisp on-device to transparent PNGs.
/// Zero external URLs, zero copyrighted/copied artwork.
class VectorStickerDef {
  const VectorStickerDef({
    required this.id,
    required this.label,
    required this.category,
    required this.color,
    required this.accent,
  });

  final String id;
  final String label;
  final String category;
  final Color color;
  final Color accent;
}

const vectorStickerCategories = ['Arrows', 'Badges', 'Shapes', 'Symbols', 'Callouts'];

const vectorStickers = <VectorStickerDef>[
  VectorStickerDef(id: 'arrow_right_bold', label: 'Arrow Right', category: 'Arrows', color: Color(0xFFFACC15), accent: Color(0xFF111827)),
  VectorStickerDef(id: 'arrow_curve_up', label: 'Growth Arrow', category: 'Arrows', color: Color(0xFF22C55E), accent: Color(0xFFFFFFFF)),
  VectorStickerDef(id: 'arrow_loop', label: 'Loop Arrow', category: 'Arrows', color: Color(0xFF38BDF8), accent: Color(0xFF0F172A)),
  VectorStickerDef(id: 'arrow_target_down', label: 'Look Down', category: 'Arrows', color: Color(0xFFF43F5E), accent: Color(0xFFFFFFFF)),
  VectorStickerDef(id: 'badge_new', label: 'NEW Pill', category: 'Badges', color: Color(0xFFEF4444), accent: Color(0xFFFFFFFF)),
  VectorStickerDef(id: 'badge_pro', label: 'PRO Tag', category: 'Badges', color: Color(0xFFFACC15), accent: Color(0xFF09090B)),
  VectorStickerDef(id: 'badge_live', label: 'LIVE Dot', category: 'Badges', color: Color(0xFFDC2626), accent: Color(0xFFFFFFFF)),
  VectorStickerDef(id: 'badge_tip', label: 'TOP TIP', category: 'Badges', color: Color(0xFF2563EB), accent: Color(0xFFFFFFFF)),
  VectorStickerDef(id: 'shape_circle_ring', label: 'Focus Ring', category: 'Shapes', color: Color(0xFFFACC15), accent: Color(0xFFFFFFFF)),
  VectorStickerDef(id: 'shape_box_frame', label: 'Focus Box', category: 'Shapes', color: Color(0xFF38BDF8), accent: Color(0xFFFFFFFF)),
  VectorStickerDef(id: 'shape_spark_star', label: 'Starburst', category: 'Shapes', color: Color(0xFFF59E0B), accent: Color(0xFFFFFBEB)),
  VectorStickerDef(id: 'shape_bracket', label: 'Corner Bracket', category: 'Shapes', color: Color(0xFFFFFFFF), accent: Color(0xFF111827)),
  VectorStickerDef(id: 'symbol_check', label: 'Checkmark', category: 'Symbols', color: Color(0xFF22C55E), accent: Color(0xFFFFFFFF)),
  VectorStickerDef(id: 'symbol_cross', label: 'Wrong X', category: 'Symbols', color: Color(0xFFEF4444), accent: Color(0xFFFFFFFF)),
  VectorStickerDef(id: 'symbol_warning', label: 'Warning', category: 'Symbols', color: Color(0xFFFACC15), accent: Color(0xFF111827)),
  VectorStickerDef(id: 'symbol_bolt', label: 'Lightning', category: 'Symbols', color: Color(0xFF38BDF8), accent: Color(0xFFFFFFFF)),
  VectorStickerDef(id: 'callout_bubble', label: 'Speech Bubble', category: 'Callouts', color: Color(0xFFFFFFFF), accent: Color(0xFF111827)),
  VectorStickerDef(id: 'callout_rec', label: 'REC Frame', category: 'Callouts', color: Color(0xFFEF4444), accent: Color(0xFFFFFFFF)),
];

class VectorStickerPainter extends CustomPainter {
  const VectorStickerPainter(this.def);
  final VectorStickerDef def;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;
    final cy = h / 2;
    final stroke = Paint()
      ..color = def.color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.08
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = def.color;

    switch (def.id) {
      case 'arrow_right_bold':
        final p = Path()
          ..moveTo(w * 0.14, cy)
          ..lineTo(w * 0.72, cy)
          ..moveTo(w * 0.52, h * 0.28)
          ..lineTo(w * 0.84, cy)
          ..lineTo(w * 0.52, h * 0.72);
        canvas.drawPath(p, stroke);
      case 'arrow_curve_up':
        final p = Path()
          ..moveTo(w * 0.16, h * 0.76)
          ..quadraticBezierTo(w * 0.42, h * 0.62, w * 0.78, h * 0.22);
        canvas.drawPath(p, stroke);
        final head = Path()
          ..moveTo(w * 0.54, h * 0.22)
          ..lineTo(w * 0.80, h * 0.20)
          ..lineTo(w * 0.78, h * 0.46);
        canvas.drawPath(head, stroke);
      case 'arrow_loop':
        canvas.drawArc(Rect.fromLTWH(w * 0.2, h * 0.2, w * 0.6, h * 0.6), math.pi * 0.15, math.pi * 1.55, false, stroke);
        final head = Path()
          ..moveTo(w * 0.60, h * 0.12)
          ..lineTo(w * 0.79, h * 0.24)
          ..lineTo(w * 0.66, h * 0.42);
        canvas.drawPath(head, stroke);
      case 'arrow_target_down':
        final p = Path()
          ..moveTo(cx, h * 0.14)
          ..lineTo(cx, h * 0.74)
          ..moveTo(w * 0.26, h * 0.54)
          ..lineTo(cx, h * 0.84)
          ..lineTo(w * 0.74, h * 0.54);
        canvas.drawPath(p, stroke);
      case 'badge_new':
      case 'badge_pro':
      case 'badge_live':
      case 'badge_tip':
        final rect = RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.08, h * 0.28, w * 0.84, h * 0.44), Radius.circular(h * 0.22));
        canvas.drawRRect(rect, fill);
        final label = switch (def.id) { 'badge_new' => 'NEW', 'badge_pro' => 'PRO', 'badge_live' => '● LIVE', _ => 'TIP' };
        final tp = TextPainter(
          text: TextSpan(text: label, style: TextStyle(color: def.accent, fontSize: h * 0.22, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(cx - tp.width / 2, cy - tp.height / 2));
      case 'shape_circle_ring':
        canvas.drawCircle(Offset(cx, cy), w * 0.36, stroke);
      case 'shape_box_frame':
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.14, h * 0.18, w * 0.72, h * 0.64), Radius.circular(w * 0.06)), stroke);
      case 'shape_spark_star':
        final path = Path();
        for (var i = 0; i < 16; i++) {
          final a = i * math.pi / 8 - math.pi / 2;
          final r = i.isEven ? w * 0.42 : w * 0.22;
          final pt = Offset(cx + math.cos(a) * r, cy + math.sin(a) * r);
          if (i == 0) {
            path.moveTo(pt.dx, pt.dy);
          } else {
            path.lineTo(pt.dx, pt.dy);
          }
        }
        path.close();
        canvas.drawPath(path, fill);
      case 'shape_bracket':
        final l = w * 0.14, r = w * 0.86, t = h * 0.16, b = h * 0.84, arm = w * 0.18;
        final p = Path()
          ..moveTo(l, t + arm)..lineTo(l, t)..lineTo(l + arm, t)
          ..moveTo(r - arm, t)..lineTo(r, t)..lineTo(r, t + arm)
          ..moveTo(l, b - arm)..lineTo(l, b)..lineTo(l + arm, b)
          ..moveTo(r - arm, b)..lineTo(r, b)..lineTo(r, b - arm);
        canvas.drawPath(p, stroke);
      case 'symbol_check':
        canvas.drawCircle(Offset(cx, cy), w * 0.38, fill);
        final tick = Paint()..color = def.accent..style = PaintingStyle.stroke..strokeWidth = w * 0.09..strokeCap = StrokeCap.round..strokeJoin = StrokeJoin.round;
        final p = Path()..moveTo(w * 0.31, cy)..lineTo(w * 0.45, h * 0.64)..lineTo(w * 0.70, h * 0.36);
        canvas.drawPath(p, tick);
      case 'symbol_cross':
        canvas.drawCircle(Offset(cx, cy), w * 0.38, fill);
        final xp = Paint()..color = def.accent..style = PaintingStyle.stroke..strokeWidth = w * 0.09..strokeCap = StrokeCap.round;
        canvas.drawLine(Offset(w * 0.34, h * 0.34), Offset(w * 0.66, h * 0.66), xp);
        canvas.drawLine(Offset(w * 0.66, h * 0.34), Offset(w * 0.34, h * 0.66), xp);
      case 'symbol_warning':
        final tri = Path()..moveTo(cx, h * 0.14)..lineTo(w * 0.88, h * 0.84)..lineTo(w * 0.12, h * 0.84)..close();
        canvas.drawPath(tri, fill);
        final exc = Paint()..color = def.accent..style = PaintingStyle.stroke..strokeWidth = w * 0.08..strokeCap = StrokeCap.round;
        canvas.drawLine(Offset(cx, h * 0.38), Offset(cx, h * 0.62), exc);
        canvas.drawCircle(Offset(cx, h * 0.73), w * 0.045, Paint()..color = def.accent);
      case 'symbol_bolt':
        final bolt = Path()
          ..moveTo(w * 0.56, h * 0.10)
          ..lineTo(w * 0.24, h * 0.54)
          ..lineTo(w * 0.48, h * 0.54)
          ..lineTo(w * 0.42, h * 0.90)
          ..lineTo(w * 0.76, h * 0.44)
          ..lineTo(w * 0.52, h * 0.44)
          ..close();
        canvas.drawPath(bolt, fill);
      case 'callout_bubble':
        final bub = Path()
          ..addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.10, h * 0.20, w * 0.80, h * 0.52), Radius.circular(w * 0.14)))
          ..moveTo(w * 0.30, h * 0.70)..lineTo(w * 0.24, h * 0.88)..lineTo(w * 0.46, h * 0.70);
        canvas.drawPath(bub, fill);
        final dot = Paint()..color = def.accent;
        for (var i = 0; i < 3; i++) {
          canvas.drawCircle(Offset(w * (0.34 + i * 0.16), h * 0.46), w * 0.045, dot);
        }
      case 'callout_rec':
        canvas.drawCircle(Offset(w * 0.24, cy), w * 0.09, fill);
        final tp = TextPainter(
          text: TextSpan(text: 'REC', style: TextStyle(color: def.accent, fontSize: h * 0.22, fontWeight: FontWeight.w900, letterSpacing: 2)),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(w * 0.38, cy - tp.height / 2));
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.08, h * 0.28, w * 0.84, h * 0.44), Radius.circular(w * 0.08)), stroke..strokeWidth = w * 0.04);
    }
  }

  @override
  bool shouldRepaint(covariant VectorStickerPainter oldDelegate) => oldDelegate.def.id != def.id;
}

Future<Uint8List> renderVectorStickerPng(VectorStickerDef def, {int sizePx = 512}) async {
  final size = Size(sizePx.toDouble(), sizePx.toDouble());
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec, Offset.zero & size);
  VectorStickerPainter(def).paint(canvas, size);
  final pic = rec.endRecording();
  final img = await pic.toImage(sizePx, sizePx);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  pic.dispose();
  if (data == null) throw StateError('Failed to encode sticker PNG.');
  return data.buffer.asUint8List();
}
