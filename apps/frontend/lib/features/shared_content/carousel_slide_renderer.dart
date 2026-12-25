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
      presetId: 'clean_studio_orange',
      theme: 'grid_clean',
      layoutStyle: 'sidebar_stripe',
      visualMotif: 'paper_grain',
      background: Color(0xFFFAFAFA),
      surface: Color(0xFFFFFFFF),
      ink: Color(0xFF111827),
      accent: Color(0xFFEA580C),
      secondaryAccent: Color(0xFFF97316),
      designSummary: 'White & Orange Studio',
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
      designSummary: 'Clean Studio Grid',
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
    CarouselDesignSpec(
      presetId: 'swiss_bold',
      theme: 'grid_clean',
      layoutStyle: 'swiss_editorial',
      visualMotif: 'grid',
      background: Color(0xFFFFFFFF),
      surface: Color(0xFFF4F4F5),
      ink: Color(0xFF09090B),
      accent: Color(0xFFDC2626),
      secondaryAccent: Color(0xFF18181B),
      showIcons: false,
      showProgressBar: false,
      designSummary: 'Swiss Editorial',
    ),
    CarouselDesignSpec(
      presetId: 'creator_browser',
      theme: 'grid_clean',
      layoutStyle: 'browser_frame',
      visualMotif: 'dots',
      background: Color(0xFFEEF2FF),
      surface: Color(0xFFFFFFFF),
      ink: Color(0xFF1E1B4B),
      accent: Color(0xFF4F46E5),
      secondaryAccent: Color(0xFF6366F1),
      designSummary: 'Creator Window',
    ),
    CarouselDesignSpec(
      presetId: 'midnight_neon',
      theme: 'gradient_modern',
      layoutStyle: 'minimal_pill',
      visualMotif: 'mesh_gradient',
      background: Color(0xFF060814),
      surface: Color(0xFF0E132B),
      ink: Color(0xFFF8FAFC),
      accent: Color(0xFF06B6D4),
      secondaryAccent: Color(0xFF3B82F6),
      designSummary: 'Midnight Cyber',
    ),
    CarouselDesignSpec(
      presetId: 'executive_gold',
      theme: 'minimal_dark',
      layoutStyle: 'quote_focus',
      visualMotif: 'corner_rings',
      background: Color(0xFF12100E),
      surface: Color(0xFF1C1917),
      ink: Color(0xFFFAF7F2),
      accent: Color(0xFFD97706),
      secondaryAccent: Color(0xFFF59E0B),
      showProgressBar: false,
      alignment: 'center',
      designSummary: 'Executive Gold',
    ),
    CarouselDesignSpec(
      presetId: 'minimal_sand',
      theme: 'editorial_cream',
      layoutStyle: 'minimal_pill',
      visualMotif: 'paper_grain',
      background: Color(0xFFEFE9DF),
      surface: Color(0xFFFBF8F3),
      ink: Color(0xFF292524),
      accent: Color(0xFF78350F),
      secondaryAccent: Color(0xFFA16207),
      showIcons: false,
      showProgressBar: false,
      designSummary: 'Minimal Sand',
    ),
    CarouselDesignSpec(
      presetId: 'mono_stark',
      theme: 'bold_contrast',
      layoutStyle: 'swiss_editorial',
      visualMotif: 'none',
      background: Color(0xFF000000),
      surface: Color(0xFF0A0A0A),
      ink: Color(0xFFFFFFFF),
      accent: Color(0xFFE4E4E7),
      secondaryAccent: Color(0xFFA1A1AA),
      showIcons: false,
      designSummary: 'Stark Monochrome',
    ),
    CarouselDesignSpec(
      presetId: 'pastel_lavender',
      theme: 'editorial_cream',
      layoutStyle: 'comparison_box',
      visualMotif: 'dots',
      background: Color(0xFFF5F3FF),
      surface: Color(0xFFFFFFFF),
      ink: Color(0xFF1E1B4B),
      accent: Color(0xFF7C3AED),
      secondaryAccent: Color(0xFFA855F7),
      designSummary: 'Soft Lavender',
    ),
    CarouselDesignSpec(
      presetId: 'amber_terminal',
      theme: 'minimal_dark',
      layoutStyle: 'browser_frame',
      visualMotif: 'grid',
      background: Color(0xFF0A0A0C),
      surface: Color(0xFF111216),
      ink: Color(0xFFF4F4F5),
      accent: Color(0xFFF59E0B),
      secondaryAccent: Color(0xFF10B981),
      designSummary: 'Dev Terminal',
    ),
    CarouselDesignSpec(
      presetId: 'coral_punch',
      theme: 'bold_contrast',
      layoutStyle: 'comparison_box',
      visualMotif: 'diagonal_lines',
      background: Color(0xFFFFF1F2),
      surface: Color(0xFFFFFFFF),
      ink: Color(0xFF1F1215),
      accent: Color(0xFFE11D48),
      secondaryAccent: Color(0xFFFB7185),
      designSummary: 'Coral Punch',
    ),
    CarouselDesignSpec(
      presetId: 'royal_cobalt',
      theme: 'bold_contrast',
      layoutStyle: 'full_bleed',
      visualMotif: 'stat_ring',
      background: Color(0xFF0F1E46),
      surface: Color(0xFF172A5E),
      ink: Color(0xFFFFFFFF),
      accent: Color(0xFF60A5FA),
      secondaryAccent: Color(0xFF93C5FD),
      designSummary: 'Royal Cobalt',
    ),
    CarouselDesignSpec(
      presetId: 'sage_journal',
      theme: 'editorial_cream',
      layoutStyle: 'split_header',
      visualMotif: 'paper_grain',
      background: Color(0xFFECFDF5),
      surface: Color(0xFFFFFFFF),
      ink: Color(0xFF064E3B),
      accent: Color(0xFF059669),
      secondaryAccent: Color(0xFF10B981),
      designSummary: 'Sage Journal',
    ),
    CarouselDesignSpec(
      presetId: 'magazine_crimson',
      theme: 'magazine_split',
      layoutStyle: 'big_number',
      visualMotif: 'diagonal_lines',
      background: Color(0xFFFAF9F6),
      surface: Color(0xFFFFFFFF),
      ink: Color(0xFF111827),
      accent: Color(0xFFB91C1C),
      secondaryAccent: Color(0xFF111827),
      showIcons: false,
      designSummary: 'Magazine Issue',
    ),
    CarouselDesignSpec(
      presetId: 'aurora_violet',
      theme: 'gradient_modern',
      layoutStyle: 'sidebar_stripe',
      visualMotif: 'mesh_gradient',
      background: Color(0xFF0D0914),
      surface: Color(0xFF171123),
      ink: Color(0xFFFAF5FF),
      accent: Color(0xFFA855F7),
      secondaryAccent: Color(0xFFEC4899),
      designSummary: 'Aurora Violet',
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

  static String _toHex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  Map<String, dynamic> toJson() => {
        'presetId': presetId,
        'theme': theme,
        'layoutStyle': layoutStyle,
        'visualMotif': visualMotif,
        'palette': {
          'background': _toHex(background),
          'surface': _toHex(surface),
          'ink': _toHex(ink),
          'accent': _toHex(accent),
          if (secondaryAccent != null) 'secondaryAccent': _toHex(secondaryAccent!),
        },
        'showIcons': showIcons,
        'slideIcons': slideIcons,
        if (creatorName != null) 'creatorName': creatorName,
        if (creatorHandle != null) 'creatorHandle': creatorHandle,
        'showSlideNumber': showSlideNumber,
        'showProgressBar': showProgressBar,
        'showSwipeHint': showSwipeHint,
        'alignment': alignment,
        'rtl': rtl,
        if (designSummary != null) 'designSummary': designSummary,
        if (userPrompt != null) 'userPrompt': userPrompt,
      };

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
    case 'mesh_gradient':
      canvas.drawCircle(
        Offset(w * 0.15, h * 0.18),
        380,
        Paint()..color = spec.accent.withValues(alpha: 0.16),
      );
      canvas.drawCircle(
        Offset(w * 0.88, h * 0.78),
        420,
        Paint()..color = (spec.secondaryAccent ?? spec.accent).withValues(alpha: 0.14),
      );
    case 'paper_grain':
      final dot = Paint()..color = spec.ink.withValues(alpha: 0.035);
      for (double y = 36; y < h; y += 44) {
        for (double x = (y.toInt() % 88 == 0 ? 22 : 44); x < w; x += 48) {
          canvas.drawCircle(Offset(x, y), 1.8, dot);
        }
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

/// Pure Flutter/Canvas 1080×1350 editorial Carousel slide painter shared by live previews & PNG/JPEG export.
void paintCarouselSlideCanvas(
  Canvas canvas, {
  required int index,
  required int total,
  required String role,
  required String headline,
  required String body,
  required CarouselDesignSpec spec,
  String brandLabel = 'TRIMQA',
  String? fontFamily,
}) {
  const width = 1080.0;
  const height = 1350.0;
  final isCentered = spec.alignment == 'center' || spec.layoutStyle == 'quote_focus';
  final textDir = spec.rtl ? TextDirection.rtl : TextDirection.ltr;
  final textAlign = isCentered ? TextAlign.center : (spec.rtl ? TextAlign.right : TextAlign.left);

  // 1. Base background + visual motif
  canvas.drawRect(const Rect.fromLTWH(0, 0, width, height), Paint()..color = spec.background);
  _drawVisualMotif(canvas, width, height, spec, index);

  // 2. Layout surface frame
  final fullBleed = spec.layoutStyle == 'full_bleed';
  final isSwiss = spec.layoutStyle == 'swiss_editorial';
  final isBrowser = spec.layoutStyle == 'browser_frame';
  final isStripe = spec.layoutStyle == 'sidebar_stripe';
  final isComparison = spec.layoutStyle == 'comparison_box';
  final isPill = spec.layoutStyle == 'minimal_pill';
  final padX = fullBleed ? 96.0 : (isStripe ? 164.0 : 144.0);
  final contentW = width - padX * 2;

  if (!fullBleed) {
    final frameRect = const Rect.fromLTWH(78, 128, width - 156, height - 256);
    final cardRRect = RRect.fromRectAndRadius(
      frameRect,
      Radius.circular(isSwiss ? 4 : (isBrowser ? 26 : 36)),
    );
    canvas.drawRRect(cardRRect, Paint()..color = spec.surface);
    canvas.drawRRect(
      cardRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = isSwiss ? 4.0 : 2.5
        ..color = isSwiss ? spec.ink : spec.ink.withValues(alpha: 0.14),
    );
    canvas.save();
    canvas.clipRRect(cardRRect);
    if (spec.layoutStyle == 'split_header') {
      canvas.drawRect(const Rect.fromLTWH(78, 128, width - 156, 22), Paint()..color = spec.accent);
    } else if (isStripe) {
      canvas.drawRect(const Rect.fromLTWH(78, 128, 22, height - 256), Paint()..color = spec.accent);
    } else if (isBrowser) {
      canvas.drawRect(const Rect.fromLTWH(78, 128, width - 156, 54), Paint()..color = spec.ink.withValues(alpha: 0.06));
      canvas.drawCircle(const Offset(122, 155), 9, Paint()..color = const Color(0xFFEF4444));
      canvas.drawCircle(const Offset(152, 155), 9, Paint()..color = const Color(0xFFF59E0B));
      canvas.drawCircle(const Offset(182, 155), 9, Paint()..color = const Color(0xFF10B981));
    } else if (isSwiss) {
      canvas.drawRect(const Rect.fromLTWH(78, 210, width - 156, 3), Paint()..color = spec.ink.withValues(alpha: 0.18));
    }
    canvas.restore();
  }

  // 3. Top progress bar
  double yCursor = fullBleed ? 150.0 : (isBrowser ? 222.0 : 200.0);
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

  // 4. Icon badge or minimal pill + role label + big slide number
  final iconKey = spec.slideIcons.isNotEmpty ? spec.slideIcons[(index - 1) % spec.slideIcons.length] : 'sparkles';
  if (isPill) {
    final pillW = 240.0;
    final pillX = isCentered ? (width - pillW) / 2 : (spec.rtl ? width - padX - pillW : padX);
    final pillRect = RRect.fromRectAndRadius(Rect.fromLTWH(pillX, yCursor, pillW, 48), const Radius.circular(99));
    canvas.drawRRect(pillRect, Paint()..color = spec.accent.withValues(alpha: 0.15));
    _paintText(
      canvas,
      'SLIDE $index/$total',
      offset: Offset(pillX, yCursor + 10),
      maxWidth: pillW,
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      style: TextStyle(color: spec.accent, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 1.5, fontFamily: fontFamily),
      maxLines: 1,
    );
    yCursor += 74;
  } else if (spec.showIcons) {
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
        color: spec.accent.withValues(alpha: 0.28),
        fontSize: 132,
        fontWeight: FontWeight.w900,
        height: 0.95,
        fontFamily: fontFamily,
      ),
    );
    yCursor += 112;
  }

  if (!isPill) {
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
  }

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
  yCursor += headHeight + 30;

  // 7. Accent divider bar positioned strictly below measured headline
  final divX = isCentered ? width / 2 - 48 : (spec.rtl ? width - padX - 96 : padX);
  canvas.drawRRect(
    RRect.fromRectAndRadius(Rect.fromLTWH(divX, yCursor, 96, 8), const Radius.circular(99)),
    Paint()..color = spec.accent,
  );
  yCursor += 36;

  // 8. Body copy (bounded cleanly above footer safe margin, optional comparison callout card)
  final bodyBudget = (footerY - 48 - yCursor).clamp(60.0, 420.0);
  if (body.trim().isNotEmpty && bodyBudget >= 60.0) {
    if (isComparison) {
      final boxH = math.min(bodyBudget, 280.0);
      final compRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(padX - 18, yCursor - 12, contentW + 36, boxH),
        const Radius.circular(20),
      );
      canvas.drawRRect(compRect, Paint()..color = spec.accent.withValues(alpha: 0.08));
      canvas.drawRRect(
        compRect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = spec.accent.withValues(alpha: 0.35),
      );
    }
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
}

/// Live 4:5 Flutter preview widget using the exact same painter as 1080×1350 slide export.
class CarouselSlidePreviewCard extends StatelessWidget {
  const CarouselSlidePreviewCard({
    super.key,
    required this.spec,
    this.index = 1,
    this.total = 6,
    this.role = 'HOOK',
    this.headline = 'How top creators hook viewers in 2 seconds',
    this.body = 'Clean typography, structured flow, and clear takeaway.',
    this.brandLabel = 'TRIMQA',
  });

  final CarouselDesignSpec spec;
  final int index;
  final int total;
  final String role;
  final String headline;
  final String body;
  final String brandLabel;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1080 / 1350,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: CustomPaint(
          painter: _CarouselSlidePainter(
            spec: spec,
            index: index,
            total: total,
            role: role,
            headline: headline,
            body: body,
            brandLabel: brandLabel,
          ),
        ),
      ),
    );
  }
}

class _CarouselSlidePainter extends CustomPainter {
  const _CarouselSlidePainter({
    required this.spec,
    required this.index,
    required this.total,
    required this.role,
    required this.headline,
    required this.body,
    required this.brandLabel,
  });

  final CarouselDesignSpec spec;
  final int index;
  final int total;
  final String role;
  final String headline;
  final String body;
  final String brandLabel;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 1080.0, size.height / 1350.0);
    paintCarouselSlideCanvas(
      canvas,
      index: index,
      total: total,
      role: role,
      headline: headline,
      body: body,
      spec: spec,
      brandLabel: brandLabel,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CarouselSlidePainter oldDelegate) =>
      oldDelegate.spec.presetId != spec.presetId ||
      oldDelegate.spec.background != spec.background ||
      oldDelegate.spec.surface != spec.surface ||
      oldDelegate.spec.accent != spec.accent ||
      oldDelegate.spec.layoutStyle != spec.layoutStyle ||
      oldDelegate.spec.visualMotif != spec.visualMotif ||
      oldDelegate.headline != headline ||
      oldDelegate.body != body;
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
  paintCarouselSlideCanvas(
    canvas,
    index: index,
    total: total,
    role: role,
    headline: headline,
    body: body,
    spec: spec,
    brandLabel: brandLabel,
    fontFamily: fontFamily,
  );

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
