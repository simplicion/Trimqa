import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Graphic badge callouts drawn locally on the phone as transparent PNGs (zero emojis, zero downloads).
const stickerEmojis = [
  'HOT', 'NEW', 'PRO', 'TOP', 'WIN', '100%', 'TIP', 'LIVE',
  'VIP', 'WOW', 'YES', 'GO', 'MAX', 'KEY', 'BEST', 'NOW',
];

/// Draws a crisp rounded graphic badge for [emoji] centred on a transparent [size]² PNG at [outPath].
Future<String> renderEmojiSticker(String emoji, String outPath, {int size = 512}) async {
  final out = File(outPath);
  if (out.existsSync() && out.lengthSync() > 0) return outPath;
  final label = emoji.trim().isEmpty ? 'PRO' : emoji.trim();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final tp = TextPainter(
    text: TextSpan(
      text: label,
      style: TextStyle(
        fontSize: size * (label.length <= 3 ? 0.34 : 0.26),
        fontWeight: FontWeight.w900,
        color: Colors.white,
        letterSpacing: 2,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  final padX = size * 0.14;
  final padY = size * 0.1;
  final w = (tp.width + padX * 2).clamp(size * 0.5, size * 0.94);
  final h = (tp.height + padY * 2).clamp(size * 0.34, size * 0.6);
  final rect = Rect.fromCenter(
    center: Offset(size / 2, size / 2),
    width: w,
    height: h,
  );
  final rrect = RRect.fromRectAndRadius(rect, Radius.circular(h * 0.28));
  canvas.drawRRect(
    rrect,
    Paint()..color = const Color(0xFF1D4ED8),
  );
  canvas.drawRRect(
    rrect,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size * 0.025
      ..color = Colors.white,
  );
  tp.paint(canvas, Offset((size - tp.width) / 2, (size - tp.height) / 2));

  final image = await recorder.endRecording().toImage(size, size);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  if (png == null) throw StateError('Could not draw the sticker');
  out.parent.createSync(recursive: true);
  await out.writeAsBytes(png.buffer.asUint8List(), flush: true);
  return outPath;
}
