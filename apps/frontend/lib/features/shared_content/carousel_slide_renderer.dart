import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/media/gallery_saver.dart';
import '../../core/media/social_media_image_prep.dart';

/// Prompt-driven visual spec for 1080×1350 Carousel PNGs (mirrors `CarouselDesignSpecSchema`).
class CarouselDesignSpec {
  const CarouselDesignSpec({
    this.presetId = 'obsidian_blue',
    this.theme = 'minimal_dark',
    this.layoutStyle = 'classic_card',
    this.visualMotif = 'orb_glow',
    this.background = const Color(0xFF09090B),
    this.surface = const Color(0xFF141418),
    this.ink = const Color(0xFFFAFAFA),
    this.accent = const Color(0xFF0066FF),
    this.secondaryAccent,
    this.showIcons = true,
    this.slideIcons = const ['bolt', 'warning', 'bulb', 'chart', 'check', 'rocket'],
    this.creatorName,
    this.creatorHandle,
    this.showSlideNumber = true,
    this.showProgressBar = true,
    this.showSwipeHint = true,
    this.alignment = 'left',
    this.rtl = false,
    this.designSummary,
    this.userPrompt,
  });

  final String presetId;
  final String theme;
  final String layoutStyle;
  final String visualMotif;
  final Color background;
  final Color surface;
  final Color ink;
  final Color accent;
  final Color? secondaryAccent;
  final bool showIcons;
  final List<String> slideIcons;
  final String? creatorName;
  final String? creatorHandle;
  final bool showSlideNumber;
  final bool showProgressBar;
  final bool showSwipeHint;
  final String alignment; // left | center
  final bool rtl;
  final String? designSummary;
  final String? userPrompt;

  static const presets = <CarouselDesignSpec>[
    CarouselDesignSpec(
      presetId: 'obsidian_blue',
      theme: 'minimal_dark',
      layoutStyle: 'classic_card',
      visualMotif: 'orb_glow',
      background: Color(0xFF09090B),
      surface: Color(0xFF141418),
      ink: Color(0xFFFAFAFA),
      accent: Color(0xFF0066FF),
      secondaryAccent: Color(0xFF3B82F6),
      designSummary: 'Obsidian Blue',
    ),
    CarouselDesignSpec(
      presetId: 'editorial_cream',
      theme: 'editorial_cream',
      layoutStyle: 'split_header',
      visualMotif: 'dots',
      background: Color(0xFFF5F0E6),
      surface: Color(0xFFFFFDF8),
      ink: Color(0xFF171717),
      accent: Color(0xFFB45309),
      secondaryAccent: Color(0xFF1E293B),
      designSummary: 'Editorial Cream',
    ),
    CarouselDesignSpec(
      presetId: 'clean_light',
      theme: 'grid_clean',
      layoutStyle: 'big_number',
      visualMotif: 'grid',
      background: Color(0xFFF8FAFC),
      surface: Color(0xFFFFFFFF),
      ink: Color(0xFF0F172A),
      accent: Color(0xFF2563EB),
      secondaryAccent: Color(0xFF64748B),
      designSummary: 'Clean Light',
    ),
    CarouselDesignSpec(
      presetId: 'bold_sunset',
      theme: 'bold_contrast',
      layoutStyle: 'full_bleed',
      visualMotif: 'corner_rings',
      background: Color(0xFF111827),
      surface: Color(0xFF1F2937),
      ink: Color(0xFFF9FAFB),
      accent: Color(0xFFF97316),
      secondaryAccent: Color(0xFFFBBF24),
      designSummary: 'Bold Sunset',
    ),
    CarouselDesignSpec(
      presetId: 'slate_magazine',
      theme: 'magazine_split',
      layoutStyle: 'quote_focus',
      visualMotif: 'diagonal_lines',
      background: Color(0xFF0F172A),
      surface: Color(0xFF1E293B),
      ink: Color(0xFFF8FAFC),
      accent: Color(0xFF38BDF8),
      secondaryAccent: Color(0xFF818CF8),
      showProgressBar: false,
      alignment: 'center',
      designSummary: 'Slate Magazine',
    ),
    CarouselDesignSpec(
      presetId: 'emerald_minimal',
      theme: 'minimal_dark',
      layoutStyle: 'classic_card',
      visualMotif: 'stat_ring',
      background: Color(0xFF090D0B),
      surface: Color(0xFF111916),
      ink: Color(0xFFF4FBF7),
      accent: Color(0xFF10B981),
      secondaryAccent: Color(0xFF34D399),
      designSummary: 'Emerald Dark',
    ),
  ];

  static Color _hex(Object? raw, Color fallback) {
    final s = raw?.toString().trim() ?? '';
    final m = RegExp(r'^#([0-9A-Fa-f]{6})$').firstMatch(s);
    if (m == null) return fallback;
    return Color(int.parse('FF${m.group(1)}', radix: 16));
  }

  factory CarouselDesignSpec.fromJson(Map<String, dynamic> j) {
    final pal = j['palette'] is Map ? Map<String, dynamic>.from(j['palette'] as Map) : const <String, dynamic>{};
    return CarouselDesignSpec(
      presetId: (j['presetId'] ?? 'custom').toString(),
      theme: (j['theme'] ?? 'minimal_dark').toString(),
      layoutStyle: (j['layoutStyle'] ?? 'classic_card').toString(),
      visualMotif: (j['visualMotif'] ?? 'orb_glow').toString(),
      background: _hex(pal['background'], const Color(0xFF09090B)),
      surface: _hex(pal['surface'], const Color(0xFF141418)),
      ink: _hex(pal['ink'], const Color(0xFFFAFAFA)),
      accent: _hex(pal['accent'], const Color(0xFF0066FF)),
      secondaryAccent: pal['secondaryAccent'] != null ? _hex(pal['secondaryAccent'], const Color(0xFF3B82F6)) : null,
      showIcons: j['showIcons'] != false,
      slideIcons: j['slideIcons'] is List
          ? (j['slideIcons'] as List).map((e) => e.toString()).toList()
          : const ['bolt', 'warning', 'bulb', 'chart', 'check', 'rocket'],
      creatorName: j['creatorName']?.toString(),
      creatorHandle: j['creatorHandle']?.toString(),
      showSlideNumber: j['showSlideNumber'] != false,
      showProgressBar: j['showProgressBar'] != false,
      showSwipeHint: j['showSwipeHint'] != false,
      alignment: j['alignment']?.toString() == 'center' ? 'center' : 'left',
      rtl: j['rtl'] == true,
      designSummary: j['designSummary']?.toString(),
      userPrompt: j['userPrompt']?.toString(),
    );
  }

  CarouselDesignSpec copyWith({
    String? creatorName,
    String? creatorHandle,
    Color? accent,
    bool? showIcons,
    bool? rtl,
  }) =>
      CarouselDesignSpec(
        presetId: presetId,
        theme: theme,
        layoutStyle: layoutStyle,
        visualMotif: visualMotif,
        background: background,
        surface: surface,
        ink: ink,
        accent: accent ?? this.accent,
        secondaryAccent: secondaryAccent,
        showIcons: showIcons ?? this.showIcons,
        slideIcons: slideIcons,
        creatorName: creatorName ?? this.creatorName,
        creatorHandle: creatorHandle ?? this.creatorHandle,
        showSlideNumber: showSlideNumber,
        showProgressBar: showProgressBar,
        showSwipeHint: showSwipeHint,
        alignment: alignment,
        rtl: rtl ?? this.rtl,
        designSummary: designSummary,
        userPrompt: userPrompt,
      );
}

IconData _iconDataForKey(String key) => switch (key.toLowerCase()) {
      'bolt' => Icons.bolt_rounded,
      'chart' => Icons.bar_chart_rounded,
      'warning' => Icons.warning_amber_rounded,
      'check' => Icons.check_circle_rounded,
      'target' => Icons.track_changes_rounded,
      'sparkles' => Icons.auto_awesome_rounded,
      'bulb' => Icons.lightbulb_rounded,
      'rocket' => Icons.rocket_launch_rounded,
      'shield' => Icons.verified_user_rounded,
      'code' => Icons.code_rounded,
      'users' => Icons.groups_rounded,
      'clock' => Icons.schedule_rounded,
      'flame' => Icons.local_fire_department_rounded,
      'layers' => Icons.layers_rounded,
      'arrow_up' => Icons.trending_up_rounded,
      'star' => Icons.star_rounded,
      'lock' => Icons.lock_rounded,
      'dollar' => Icons.attach_money_rounded,
      'brain' => Icons.psychology_rounded,
      'camera' => Icons.videocam_rounded,
      _ => Icons.auto_awesome_rounded,
    };

const _indicFontFallback = <String>[
  'Noto Sans Devanagari',
  'Noto Sans Telugu',
  'Noto Sans Tamil',
  'Noto Sans Bengali',
  'Noto Sans Gujarati',
  'Noto Sans Kannada',
  'Noto Sans Malayalam',
  'Noto Sans Gurmukhi',
  'Noto Sans Oriya',
  'Noto Nastaliq Urdu',
  'Noto Sans Arabic',
  'Noto Sans Hebrew',
  'Noto Sans Thai',
  'Noto Sans SC',
  'Noto Sans JP',
  'Noto Sans KR',
  'Noto Sans',
];

void _drawVisualMotif(Canvas canvas, double w, double h, CarouselDesignSpec spec, int index) {
  final motifPaint = Paint()..color = spec.accent.withValues(alpha: 0.11);
  switch (spec.visualMotif) {
    case 'none':
      return;
    case 'dots':
      for (double y = 60; y < h; y += 72) {
        for (double x = 60; x < w; x += 72) {
          canvas.drawCircle(Offset(x, y), 3.2, Paint()..color = spec.ink.withValues(alpha: 0.08));
        }
      }
    case 'grid':
      final p = Paint()
        ..color = spec.ink.withValues(alpha: 0.06)
        ..strokeWidth = 1.5;
      for (double x = 0; x <= w; x += 90) {
        canvas.drawLine(Offset(x, 0), Offset(x, h), p);
      }
      for (double y = 0; y <= h; y += 90) {
        canvas.drawLine(Offset(0, y), Offset(w, y), p);
      }
    case 'corner_rings':
      final ring = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = spec.accent.withValues(alpha: 0.18);
      for (final r in [140.0, 230.0, 320.0]) {
        canvas.drawCircle(Offset(w - 40, 40), r, ring);
        canvas.drawCircle(Offset(40, h - 40), r * 0.7, ring..color = spec.ink.withValues(alpha: 0.07));
      }
    case 'diagonal_lines':
      final lp = Paint()
        ..color = spec.accent.withValues(alpha: 0.07)
        ..strokeWidth = 2;
      for (double i = -h; i < w + h; i += 84) {
        canvas.drawLine(Offset(i, 0), Offset(i + h * 0.55, h), lp);
      }
    case 'stat_ring':
      final center = Offset(w - 190, 210);
      canvas.drawCircle(
        center,
        130,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 14
          ..color = spec.ink.withValues(alpha: 0.06),
      );
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: 130),
        -math.pi / 2,
        math.pi * 1.45 * ((index.clamp(1, 10)) / 6.0).clamp(0.2, 1.0),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 14
          ..strokeCap = StrokeCap.round
          ..color = spec.accent.withValues(alpha: 0.28),
      );
    case 'progress_steps':
      final y = 90.0;
      for (var s = 0; s < 6; s++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(92.0 + s * 150, y, 130, 8), const Radius.circular(99)),
          Paint()..color = s < index ? spec.accent : spec.ink.withValues(alpha: 0.14),
        );
      }
    case 'orb_glow':
    default:
      canvas.drawCircle(Offset(w * 0.5, h * 0.12), 460, motifPaint);
      canvas.drawCircle(
        Offset(w * 0.85, h * 0.88),
        320,
        Paint()..color = (spec.secondaryAccent ?? spec.accent).withValues(alpha: 0.07),
      );
  }
}

void _paintVectorIcon(Canvas canvas, Offset center, IconData icon, double size, Color color) {
  final tp = TextPainter(
    text: TextSpan(
      text: String.fromCharCode(icon.codePoint),
      style: TextStyle(
        fontSize: size,
        fontFamily: icon.fontFamily,
        package: icon.fontPackage,
        color: color,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
}

/// Pure Flutter/Canvas 1080×1350 editorial Carousel slide PNG generator.
/// Zero external network calls or server rendering cost.
Future<Uint8List> renderCarouselSlidePngBytes({
  required int index,
  required int total,
  required String role,
  required String headline,
  required String body,
  CarouselDesignSpec? designSpec,
  Color? background,
  Color? surface,
  Color? ink,
  Color? accent,
  String brandLabel = 'TRIMQA',
  String? fontFamily,
}) async {
  final spec = designSpec ??
      CarouselDesignSpec(
        background: background ?? const Color(0xFF09090B),
        surface: surface ?? const Color(0xFF141418),
        ink: ink ?? const Color(0xFFFAFAFA),
        accent: accent ?? const Color(0xFF0066FF),
      );

  const width = 1080.0;
  const height = 1350.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, width, height));
  final isCentered = spec.alignment == 'center' || spec.layoutStyle == 'quote_focus';
  final textDir = spec.rtl ? TextDirection.rtl : TextDirection.ltr;
  final textAlign = isCentered ? TextAlign.center : (spec.rtl ? TextAlign.right : TextAlign.left);

  // 1. Base background + visual motif
  canvas.drawRect(const Rect.fromLTWH(0, 0, width, height), Paint()..color = spec.background);
  _drawVisualMotif(canvas, width, height, spec, index);

  // 2. Layout surface frame
  final fullBleed = spec.layoutStyle == 'full_bleed';
  final padX = fullBleed ? 96.0 : 148.0;
  final contentW = width - padX * 2;
  if (!fullBleed) {
    final cardRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(78, 128, width - 156, height - 256),
      const Radius.circular(38),
    );
    canvas.drawRRect(cardRect, Paint()..color = spec.surface);
    canvas.drawRRect(
      cardRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = spec.ink.withValues(alpha: 0.12),
    );
    if (spec.layoutStyle == 'split_header') {
      canvas.clipRRect(cardRect);
      canvas.drawRect(const Rect.fromLTWH(78, 128, width - 156, 18), Paint()..color = spec.accent);
    }
  }

  // 3. Top progress bar
  double yCursor = fullBleed ? 150.0 : 200.0;
  if (spec.showProgressBar) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(padX, yCursor, contentW, 8), const Radius.circular(99)),
      Paint()..color = spec.ink.withValues(alpha: 0.12),
    );
    final frac = (index / total.clamp(1, 20)).clamp(0.08, 1.0);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(padX, yCursor, contentW * frac, 8), const Radius.circular(99)),
      Paint()..color = spec.accent,
    );
    yCursor += 44;
  }

  // 4. Icon badge + role label + big slide number
  final iconKey = spec.slideIcons.isNotEmpty ? spec.slideIcons[(index - 1) % spec.slideIcons.length] : 'sparkles';
  if (spec.showIcons) {
    final badgeX = isCentered ? (width / 2 - 44) : (spec.rtl ? width - padX - 88 : padX);
    final badgeRect = RRect.fromRectAndRadius(Rect.fromLTWH(badgeX, yCursor, 88, 88), const Radius.circular(24));
    canvas.drawRRect(badgeRect, Paint()..color = spec.accent.withValues(alpha: 0.14));
    canvas.drawRRect(
      badgeRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = spec.accent.withValues(alpha: 0.35),
    );
    _paintVectorIcon(canvas, Offset(badgeX + 44, yCursor + 44), _iconDataForKey(iconKey), 44, spec.accent);
    yCursor += 116;
  }

  if (spec.layoutStyle == 'big_number' && spec.showSlideNumber) {
    final numStr = index.toString().padLeft(2, '0');
    _paintText(
      canvas,
      numStr,
      offset: Offset(padX, yCursor - 18),
      maxWidth: contentW,
      textDirection: TextDirection.ltr,
      textAlign: textAlign,
      style: TextStyle(
        color: spec.accent.withValues(alpha: 0.25),
        fontSize: 132,
        fontWeight: FontWeight.w900,
        height: 0.95,
        fontFamily: fontFamily,
      ),
    );
    yCursor += 112;
  }

  final roleLabel = spec.showSlideNumber ? '$role · $index/$total'.toUpperCase() : role.toUpperCase();
  _paintText(
    canvas,
    roleLabel,
    offset: Offset(padX, yCursor),
    maxWidth: contentW,
    textDirection: textDir,
    textAlign: textAlign,
    style: TextStyle(
      color: spec.accent,
      fontSize: 27,
      fontWeight: FontWeight.w800,
      letterSpacing: 2.2,
      fontFamily: fontFamily,
      fontFamilyFallback: _indicFontFallback,
    ),
  );
  yCursor += 64;

  // 5. Quote glyph for quote_focus layout
  if (spec.layoutStyle == 'quote_focus') {
    _paintText(
      canvas,
      '“',
      offset: Offset(padX, yCursor - 18),
      maxWidth: contentW,
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      style: TextStyle(
        color: spec.accent.withValues(alpha: 0.45),
        fontSize: 110,
        fontWeight: FontWeight.w900,
        height: 0.8,
        fontFamily: fontFamily,
      ),
    );
    yCursor += 64;
  }

  // 6. Headline (measured height guarantees ZERO overlap on ANY font/script/line count!)
  final footerY = fullBleed ? height - 122.0 : height - 204.0;
  final headSize = index == 1 ? 66.0 : 56.0;
  final headHeight = _paintText(
    canvas,
    headline,
    offset: Offset(padX, yCursor),
    maxWidth: contentW,
    textDirection: textDir,
    textAlign: textAlign,
    style: TextStyle(
      color: spec.ink,
      fontSize: headSize,
      fontWeight: FontWeight.w800,
      height: 1.15,
      fontFamily: fontFamily,
      fontFamilyFallback: _indicFontFallback,
    ),
    maxLines: 4,
  );
  yCursor += headHeight + 34;

  // 7. Accent divider bar positioned strictly below measured headline
  final divX = isCentered ? width / 2 - 48 : (spec.rtl ? width - padX - 96 : padX);
  canvas.drawRRect(
    RRect.fromRectAndRadius(Rect.fromLTWH(divX, yCursor, 96, 8), const Radius.circular(99)),
    Paint()..color = spec.accent,
  );
  yCursor += 38;

  // 8. Body copy (bounded cleanly above footer safe margin)
  final bodyBudget = (footerY - 48 - yCursor).clamp(60.0, 420.0);
  if (body.trim().isNotEmpty && bodyBudget >= 60.0) {
    final maxBodyLines = (bodyBudget / (34 * 1.44)).floor().clamp(2, 6);
    _paintText(
      canvas,
      body.trim(),
      offset: Offset(padX, yCursor),
      maxWidth: contentW,
      textDirection: textDir,
      textAlign: textAlign,
      style: TextStyle(
        color: spec.ink.withValues(alpha: 0.84),
        fontSize: 34,
        fontWeight: FontWeight.w400,
        height: 1.44,
        fontFamily: fontFamily,
        fontFamilyFallback: _indicFontFallback,
      ),
      maxLines: maxBodyLines,
    );
  }

  // 9. Footer creator identity (single clean line) + swipe hint
  final footerBrand = [
    if (spec.creatorName?.trim().isNotEmpty == true) spec.creatorName!.trim() else brandLabel.trim(),
    if (spec.creatorHandle?.trim().isNotEmpty == true) spec.creatorHandle!.trim(),
  ].where((s) => s.isNotEmpty).join(' · ');

  _paintText(
    canvas,
    footerBrand.isNotEmpty ? footerBrand : brandLabel.toUpperCase(),
    offset: Offset(padX, footerY),
    maxWidth: spec.showSwipeHint && index < total ? contentW * 0.72 : contentW,
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.left,
    style: TextStyle(
      color: spec.ink.withValues(alpha: 0.56),
      fontSize: 22,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.2,
      fontFamily: fontFamily,
      fontFamilyFallback: _indicFontFallback,
    ),
    maxLines: 1,
  );
  if (spec.showSwipeHint && index < total) {
    _paintText(
      canvas,
      spec.rtl ? '← SWIPE' : 'SWIPE →',
      offset: Offset(width - padX - 180, footerY),
      maxWidth: 180,
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.right,
      style: TextStyle(color: spec.accent, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 1.4, fontFamily: fontFamily),
      maxLines: 1,
    );
  }

  final picture = recorder.endRecording();
  final image = await picture.toImage(width.toInt(), height.toInt());
  final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
  if (byteData == null) throw StateError('Failed to encode carousel slide PNG');
  return byteData.buffer.asUint8List();
}

double _paintText(
  Canvas canvas,
  String text, {
  required Offset offset,
  required double maxWidth,
  required TextStyle style,
  TextDirection textDirection = TextDirection.ltr,
  TextAlign textAlign = TextAlign.left,
  int maxLines = 2,
}) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: textDirection,
    textAlign: textAlign,
    maxLines: maxLines,
    ellipsis: '…',
  )..layout(
      minWidth: textAlign == TextAlign.left ? 0 : maxWidth,
      maxWidth: maxWidth,
    );
  tp.paint(canvas, offset);
  return tp.height;
}

/// Renders all slides to Instagram/Facebook/LinkedIn-ready 1080×1350 (4:5) JPEG files on Android
/// (with PNG fallback on web/desktop, auto-converted to JPEG by the server on publish).
Future<List<String>> generateCarouselSlideFiles({
  required String outputId,
  required List<Map> slides,
  CarouselDesignSpec? designSpec,
  String brandLabel = 'TRIMQA',
  Color accent = const Color(0xFF0066FF),
  void Function(int current, int total)? onSlideProgress,
}) async {
  final dir = Directory('${(await getTemporaryDirectory()).path}/trimqa_carousels/$outputId');
  if (!await dir.exists()) await dir.create(recursive: true);
  final paths = <String>[];
  final stamp = DateTime.now().millisecondsSinceEpoch;
  for (var i = 0; i < slides.length; i++) {
    onSlideProgress?.call(i + 1, slides.length);
    final s = slides[i];
    final bytes = await renderCarouselSlidePngBytes(
      index: (s['index'] as num?)?.toInt() ?? (i + 1),
      total: slides.length,
      role: (s['role'] ?? 'value').toString(),
      headline: (s['headline'] ?? '').toString(),
      body: (s['body'] ?? '').toString(),
      designSpec: designSpec,
      accent: accent,
      brandLabel: brandLabel,
    );
    final numTag = '${String.fromCharCode(48 + ((i + 1) ~/ 10))}${(i + 1) % 10}';
    final pngFile = File('${dir.path}/slide_${stamp}_$numTag.png');
    await pngFile.writeAsBytes(bytes, flush: true);
    final prepared = await SocialMediaImagePrep.prepareForUpload(
      pngFile.path,
      outPath: '${dir.path}/slide_${stamp}_$numTag.jpg',
      forceAspect: SocialMediaImagePrep.defaultCarouselAspect,
      maxWidth: 1080,
      quality: 92,
    );
    if (prepared.path != pngFile.path) {
      await pngFile.delete().catchError((_) => pngFile);
    }
    paths.add(prepared.path);
  }
  return paths;
}

/// Renders carousel slide dicts (`headline`, `body`, `role`) into 1080×1350 PNGs and saves each to the phone gallery.
Future<int> saveCarouselSlidesToGallery(
  List<Map<String, dynamic>> slides, {
  String brandLabel = 'TRIMQA',
  CarouselDesignSpec? designSpec,
}) async {
  var saved = 0;
  final stamp = DateTime.now().millisecondsSinceEpoch;
  for (var i = 0; i < slides.length; i++) {
    final s = slides[i];
    final bytes = await renderCarouselSlidePngBytes(
      index: i + 1,
      total: slides.length,
      role: (s['role'] ?? (i == 0 ? 'HOOK' : (i == slides.length - 1 ? 'CTA' : 'POINT'))).toString(),
      headline: (s['headline'] ?? s['title'] ?? '').toString(),
      body: (s['body'] ?? s['text'] ?? '').toString(),
      brandLabel: brandLabel,
      designSpec: designSpec,
    );
    final ok = await GallerySaver.saveImageBytes(
      bytes,
      name: 'Trimqa_Carousel_${stamp}_slide_${i + 1}.png',
    );
    if (ok) saved++;
  }
  return saved;
}
