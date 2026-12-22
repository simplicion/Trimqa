import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

/// Pure Flutter/Canvas 1080x1350 editorial Carousel slide PNG generator.
/// Zero external network calls or server rendering cost.
Future<Uint8List> renderCarouselSlidePngBytes({
  required int index,
  required int total,
  required String role,
  required String headline,
  required String body,
  Color background = const Color(0xFF09090B),
  Color surface = const Color(0xFF141418),
  Color ink = const Color(0xFFFAFAFA),
  Color accent = const Color(0xFF10B981),
  String brandLabel = 'TRIMQA',
}) async {
  const width = 1080.0;
  const height = 1350.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, width, height));

  // Background + subtle top accent glow
  canvas.drawRect(const Rect.fromLTWH(0, 0, width, height), Paint()..color = background);
  canvas.drawCircle(
    const Offset(width * 0.5, height * 0.14),
    420,
    Paint()..color = accent.withValues(alpha: 0.10),
  );

  // Editorial framed card inside safe margins
  final cardRect = RRect.fromRectAndRadius(
    const Rect.fromLTWH(84, 150, width - 168, height - 300),
    const Radius.circular(36),
  );
  canvas.drawRRect(cardRect, Paint()..color = surface);
  canvas.drawRRect(
    cardRect,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = ink.withValues(alpha: 0.12),
  );

  // Top progress bar
  final barY = 230.0;
  const barX = 148.0;
  const barW = width - 296.0;
  canvas.drawRRect(
    RRect.fromRectAndRadius(Rect.fromLTWH(barX, barY, barW, 8), const Radius.circular(99)),
    Paint()..color = ink.withValues(alpha: 0.12),
  );
  final frac = (index / total.clamp(1, 20)).clamp(0.08, 1.0);
  canvas.drawRRect(
    RRect.fromRectAndRadius(Rect.fromLTWH(barX, barY, barW * frac, 8), const Radius.circular(99)),
    Paint()..color = accent,
  );

  // Role badge
  final roleText = '$role · $index/$total'.toUpperCase();
  _paintText(
    canvas,
    roleText,
    offset: const Offset(148, 272),
    maxWidth: barW,
    style: TextStyle(color: accent, fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: 2.2),
  );

  // Headline
  _paintText(
    canvas,
    headline,
    offset: const Offset(148, 360),
    maxWidth: barW,
    style: TextStyle(color: ink, fontSize: index == 1 ? 74 : 62, fontWeight: FontWeight.w800, height: 1.12),
    maxLines: 5,
  );

  // Divider accent line
  canvas.drawRRect(
    RRect.fromRectAndRadius(const Rect.fromLTWH(148, 790, 96, 8), const Radius.circular(99)),
    Paint()..color = accent,
  );

  // Body copy
  if (body.trim().isNotEmpty) {
    _paintText(
      canvas,
      body.trim(),
      offset: const Offset(148, 836),
      maxWidth: barW,
      style: TextStyle(color: ink.withValues(alpha: 0.80), fontSize: 38, fontWeight: FontWeight.w400, height: 1.42),
      maxLines: 7,
    );
  }

  // Footer brand label + swipe hint
  _paintText(
    canvas,
    brandLabel.toUpperCase(),
    offset: const Offset(148, height - 228),
    maxWidth: barW * 0.6,
    style: TextStyle(color: ink.withValues(alpha: 0.45), fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: 3.0),
  );
  if (index < total) {
    _paintText(
      canvas,
      'SWIPE →',
      offset: Offset(width - 330, height - 228),
      maxWidth: 190,
      style: TextStyle(color: accent, fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: 1.6),
    );
  }

  final picture = recorder.endRecording();
  final image = await picture.toImage(width.toInt(), height.toInt());
  final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
  if (byteData == null) throw StateError('Failed to encode carousel slide PNG');
  return byteData.buffer.asUint8List();
}

void _paintText(
  Canvas canvas,
  String text, {
  required Offset offset,
  required double maxWidth,
  required TextStyle style,
  int maxLines = 2,
}) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    maxLines: maxLines,
    ellipsis: '…',
  )..layout(maxWidth: maxWidth);
  tp.paint(canvas, offset);
}

/// Renders all slides to PNG files inside temporary app storage and returns their paths.
Future<List<String>> generateCarouselSlideFiles({
  required String outputId,
  required List<Map> slides,
  String brandLabel = 'TRIMQA',
  Color accent = const Color(0xFF10B981),
}) async {
  final dir = Directory('${(await getTemporaryDirectory()).path}/trimqa_carousels/$outputId');
  if (!await dir.exists()) await dir.create(recursive: true);
  final paths = <String>[];
  for (var i = 0; i < slides.length; i++) {
    final s = slides[i];
    final bytes = await renderCarouselSlidePngBytes(
      index: (s['index'] as num?)?.toInt() ?? (i + 1),
      total: slides.length,
      role: (s['role'] ?? 'value').toString(),
      headline: (s['headline'] ?? '').toString(),
      body: (s['body'] ?? '').toString(),
      accent: accent,
      brandLabel: brandLabel,
    );
    final file = File('${dir.path}/slide_${String.fromCharCode(48 + ((i + 1) ~/ 10))}${(i + 1) % 10}.png');
    await file.writeAsBytes(bytes, flush: true);
    paths.add(file.path);
  }
  return paths;
}
