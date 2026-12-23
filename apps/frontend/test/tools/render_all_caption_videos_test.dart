// App-authentic caption video renderer (driven by scripts/generate-all-caption-videos.ps1).
// Renders EVERY caption template in CaptionCatalog.templates (all V2 templates) plus all 4 classic presets
// (CLEAN, BOLD_POP, KARAOKE, BOXED) directly through the app's own CaptionV2Renderer.
// Run manually:
//   $env:CAPTION_OUT_DIR=...; flutter test test/tools/render_all_caption_videos_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/native_engine/caption_v2.dart';
import 'package:social_studio_mobile/core/network/audio_transcription_service.dart';
import 'package:social_studio_mobile/features/studio/caption_catalog.dart';
import 'package:social_studio_mobile/features/studio/caption_template_apply.dart';
import 'package:social_studio_mobile/features/studio/caption_v2_painter.dart';
import 'package:social_studio_mobile/features/studio/timeline_ops.dart';

Future<void> _registerFont(String family, String filePath) async {
  final f = File(filePath);
  if (!f.existsSync()) return;
  final bytes = f.readAsBytesSync();
  final loader = FontLoader(family)
    ..addFont(Future.value(ByteData.sublistView(bytes)));
  await loader.load();
}

Future<void> _registerAppFonts() async {
  const arial = r'C:\Windows\Fonts\arial.ttf';
  const arialBold = r'C:\Windows\Fonts\arialbd.ttf';
  const segoeBold = r'C:\Windows\Fonts\segoeuib.ttf';
  const impact = r'C:\Windows\Fonts\impact.ttf';
  const georgiaBold = r'C:\Windows\Fonts\georgiab.ttf';
  const consolasBold = r'C:\Windows\Fonts\consolab.ttf';
  const courierBold = r'C:\Windows\Fonts\courbd.ttf';
  final mono = File(courierBold).existsSync() ? courierBold : (File(consolasBold).existsSync() ? consolasBold : arialBold);

  final mapping = <String, String>{
    'Inter': segoeBold,
    'Montserrat': arialBold,
    'Poppins': segoeBold,
    'Outfit': segoeBold,
    'Roboto': arialBold,
    'Space Grotesk': arialBold,
    'Syne': impact,
    'Baloo 2': segoeBold,
    'Anton': impact,
    'Archivo Black': impact,
    'Bebas Neue': impact,
    'Playfair Display': georgiaBold,
    'Noto Serif': georgiaBold,
    'Courier Prime': mono,
    'Noto Sans': arial,
    'Noto Sans Devanagari': arialBold,
    'Mukta': arialBold,
    'Cairo': arialBold,
    'Kanit': arialBold,
  };
  for (final e in mapping.entries) {
    await _registerFont(e.key, e.value);
  }
}

Map<String, dynamic> _classicStyleToV2(Map<String, dynamic> st) {
  final anim = (st['animation'] as String?) ?? 'none';
  final bg = st['background'] as Map?;
  final activeType = switch (anim) {
    'word_pop' => 'scale-spring',
    'karaoke' => 'color-sweep',
    'word_box' => 'box-slide',
    _ => 'none',
  };
  final strokeW = (st['strokeWidthPx'] as num?)?.toDouble() ?? 0;
  final strokeColor = (st['strokeColor'] as String?) ?? '#000000';
  final highlight = (st['highlightColor'] as String?) ?? '#FFE600';
  return {
    'version': 2,
    'typography': {
      'fonts': {'latin': (st['fontFamily'] as String?) ?? 'Inter'},
      'weight': (st['fontWeight'] as num?)?.toInt() ?? 800,
      'sizePx': (st['fontSizePx'] as num?)?.toDouble() ?? 56,
      'case': st['uppercase'] == true ? 'upper' : 'none',
      'lineHeight': 1.12,
    },
    'paint': {
      'fill': {'type': 'solid', 'color': (st['textColor'] as String?) ?? '#FFFFFF'},
      'strokes': [
        if (strokeW > 0) {'color': strokeColor, 'widthPx': strokeW},
      ],
      'shadow': st['shadow'] == true ? {'xPx': 0, 'yPx': 4, 'blurPx': 6, 'color': '#000000CC'} : null,
      'background': bg != null
          ? {
              'mode': 'pill',
              'color': ((bg['color'] as String?) ?? '#000000').substring(0, 7),
              'paddingPx': (bg['paddingPx'] as num?)?.toDouble() ?? 12,
              'radiusPx': (bg['radiusPx'] as num?)?.toDouble() ?? 14,
              'opacity': 0.85,
            }
          : {'mode': 'none'},
    },
    'words': {
      'active': {
        'color': activeType == 'box-slide' ? '#FFFFFF' : highlight,
        'scale': activeType == 'scale-spring' ? 1.14 : 1.0,
        if (activeType == 'box-slide') 'background': {'color': highlight, 'paddingPx': 8, 'radiusPx': 10},
      },
      if (anim == 'word_reveal') 'resting': {'opacity': 0.0},
    },
    'motion': {
      'groupEnter': {'type': 'pop', 'durationMs': 160},
      'groupExit': {'type': 'fade', 'durationMs': 120},
      'activeWord': {'type': activeType, 'durationMs': 150},
      'intensity': 1.0,
    },
    'layout': {'position': 'lower-third', 'maxLines': 2, 'safeZone': 'reels'},
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('render all V2 templates + 4 classic presets through CaptionV2Renderer', () async {
    final outDir = Platform.environment['CAPTION_OUT_DIR'];
    final wordsPath = Platform.environment['CAPTION_WORDS_JSON'];
    final wavPath = Platform.environment['CAPTION_WAV_PATH'];
    final framesDir = Platform.environment['CAPTION_FRAMES_DIR'];
    if (outDir == null || wordsPath == null || wavPath == null || framesDir == null) {
      // Skipped automatically during normal `flutter test` runs when env vars are not set.
      return;
    }

    await _registerAppFonts();

    final width = int.tryParse(Platform.environment['CAPTION_WIDTH'] ?? '') ?? 540;
    final height = int.tryParse(Platform.environment['CAPTION_HEIGHT'] ?? '') ?? 960;
    final fps = int.tryParse(Platform.environment['CAPTION_FPS'] ?? '') ?? 24;
    final size = Size(width.toDouble(), height.toDouble());

    final rawJson = File(wordsPath).readAsStringSync();
    final sanitized = rawJson.startsWith('\uFEFF') ? rawJson.substring(1) : rawJson;
    final data = jsonDecode(sanitized) as Map<String, dynamic>;
    final totalMs = (data['durationMs'] as num).toInt();
    final words = <TranscriptWord>[
      for (final w in (data['words'] as List))
        TranscriptWord(
          text: (w as Map)['text'] as String,
          startMs: (w['startMs'] as num).toInt(),
          endMs: (w['endMs'] as num).toInt(),
        ),
    ];

    final entries = <({String id, String name, String kind, int energy})>[
      for (final t in CaptionCatalog.templates)
        (id: t.id, name: t.name, kind: 'v2', energy: t.energy),
      for (final cid in ['CLEAN', 'BOLD_POP', 'KARAOKE', 'BOXED'])
        (id: cid, name: TimelineOps.captionPresets[cid] ?? cid, kind: 'classic', energy: 3),
    ];

    final baseIr = TimelineOps.initial(
      projectId: 'caption_showcase',
      durationMs: totalMs,
      width: 1080,
      height: 1920,
      words: words,
    );

    final renderer = CaptionV2Renderer(fontFor: registeredCaptionFont, canvasWidth: 1080);
    final frameCount = ((totalMs / 1000.0) * fps).ceil();
    final bgPaint = Paint()..color = const Color(0xFF000000);
    final badgeBg = Paint()..color = const Color(0xCC141418);
    final badgeBorder = Paint()
      ..color = const Color(0xFF2D2D35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    final manifest = <Map<String, dynamic>>[];

    for (var idx = 0; idx < entries.length; idx++) {
      final entry = entries[idx];
      final numStr = (idx + 1).toString().padLeft(2, '0');
      final fileBase = '${numStr}_${entry.id}';
      final mp4Path = '$outDir/$fileBase.mp4';
      final heroPath = '$framesDir/$fileBase.png';

      // Build captions using the EXACT app pipeline (`TimelineOps` + `CaptionTemplateApply`).
      // Use generous 32 CPS budget so multi-word phrases stay intact (2–3 words per line) for visual comparison.
      var ir = TimelineOps.autoCaptions(
        baseIr,
        words,
        preset: entry.id,
        wordsPerCaption: 3,
        breakOnSilenceMs: 350,
        maxDurationMs: 3600,
        maxCharsPerSecond: 32.0,
        preRollMs: 45,
      );
      final tplObj = entry.kind == 'v2' ? CaptionCatalog.byId(entry.id) : null;
      final emPolicy = ((tplObj?.styleV2['emphasis'] as Map?)?['policy'] as String?) ?? 'auto-keyword';
      if (emPolicy != 'none') {
        ir = TimelineOps.enhanceCaptions(ir);
      }
      if (entry.kind == 'v2') {
        ir = CaptionTemplateApply.applyTemplate(ir, entry.id, languageCode: 'en');
      }

      // Pick the hero frame squarely in the middle of caption #2 (or #1) so slow fade-in styles (e.g. Film Lower-Third, Documentary) are at 100% opacity!
      final speechCaps = [for (final c in ir.captions) if (c.kind == 'caption') c];
      final sampleCap = speechCaps.length > 1 ? speechCaps[1] : speechCaps.firstOrNull;
      final heroMs = sampleCap != null
          ? (sampleCap.startMs + ((sampleCap.endMs - sampleCap.startMs) * 0.58)).round()
          : (totalMs * 0.4).round();
      final capHeroFrame = ((heroMs / 1000.0) * fps).round().clamp(0, frameCount - 1);

      // Subtle header pill identifying the exact template being demonstrated.
      final headerTp = TextPainter(
        text: TextSpan(
          children: [
            TextSpan(
              text: '$numStr/${entries.length}  ',
              style: const TextStyle(fontFamily: 'Inter', fontSize: 16, fontWeight: FontWeight.w700, color: Color(0xFF60A5FA)),
            ),
            TextSpan(
              text: '${entry.name.toUpperCase()}  ·  ${entry.id}',
              style: const TextStyle(fontFamily: 'Inter', fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFFE4E4E7)),
            ),
          ],
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: width - 48);

      final subTp = TextPainter(
        text: TextSpan(
          text: entry.kind == 'v2' ? 'V2 Template · Energy ${entry.energy}/5' : 'Classic Preset',
          style: const TextStyle(fontFamily: 'Inter', fontSize: 12, fontWeight: FontWeight.w500, color: Color(0xFFA1A1AA)),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      final durSec = (frameCount / fps).toStringAsFixed(3);
      final proc = await Process.start('ffmpeg', [
        '-y',
        '-v', 'error',
        '-f', 'rawvideo',
        '-pix_fmt', 'rgba',
        '-s', '${width}x$height',
        '-r', '$fps',
        '-i', '-',
        '-i', wavPath,
        '-af', 'apad',
        '-t', durSec,
        '-c:v', 'libx264',
        '-preset', 'veryfast',
        '-crf', '21',
        '-pix_fmt', 'yuv420p',
        '-c:a', 'aac',
        '-b:a', '128k',
        '-movflags', '+faststart',
        mp4Path,
      ]);

      final stderrBuf = StringBuffer();
      final stderrDone = proc.stderr.transform(utf8.decoder).forEach(stderrBuf.write);

      try {
        for (var f = 0; f < frameCount; f++) {
          final tMs = (f * 1000.0) / fps;
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder, Offset.zero & size);

          // Pure black studio canvas as requested.
          canvas.drawRect(Offset.zero & size, bgPaint);

          // Draw ONLY the single active caption via the REAL app CaptionV2Renderer (never overlap two captions).
          for (final cap in speechCaps) {
            if (tMs >= cap.startMs && tMs < cap.endMs) {
              final spec = CaptionSpecV2.parse(cap.style['styleV2']) ?? CaptionSpecV2.parse(_classicStyleToV2(cap.style));
              if (spec != null) {
                renderer.draw(canvas, size, cap, spec, tMs);
              }
              break;
            }
          }

          // Draw crisp template ID pill at top (well inside top safe margin so it never touches captions).
          final pillW = headerTp.width + 32;
          final pillRect = RRect.fromRectAndRadius(
            Rect.fromLTWH((width - pillW) / 2, 34, pillW, 52),
            const Radius.circular(14),
          );
          canvas.drawRRect(pillRect, badgeBg);
          canvas.drawRRect(pillRect, badgeBorder);
          headerTp.paint(canvas, Offset((width - headerTp.width) / 2, 42));
          subTp.paint(canvas, Offset((width - subTp.width) / 2, 63));

          final pic = recorder.endRecording();
          final img = await pic.toImage(width, height);
          final rgba = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
          if (f == capHeroFrame) {
            final png = await img.toByteData(format: ui.ImageByteFormat.png);
            if (png != null) {
              await File(heroPath).writeAsBytes(png.buffer.asUint8List());
            }
          }
          img.dispose();
          pic.dispose();

          if (rgba != null) {
            proc.stdin.add(rgba.buffer.asUint8List());
            await proc.stdin.flush();
          }
        }
      } catch (e) {
        await proc.stdin.close().catchError((_) {});
        await stderrDone;
        throw StateError('Pipe error on ${entry.id}: $e | ffmpeg stderr: $stderrBuf');
      }

      headerTp.dispose();
      subTp.dispose();
      await proc.stdin.close();
      final code = await proc.exitCode;
      await stderrDone;
      if (code != 0) {
        throw StateError('ffmpeg failed on ${entry.id} (exit $code): $stderrBuf');
      }
      final bytes = File(mp4Path).lengthSync();
      // ignore: avoid_print
      print('RENDERED $fileBase.mp4 (${(bytes / 1024).round()} KB)');
      manifest.add({
        'index': idx + 1,
        'id': entry.id,
        'name': entry.name,
        'kind': entry.kind,
        'energy': entry.energy,
        'file': '$fileBase.mp4',
        'sizeBytes': bytes,
      });
    }

    await File('$outDir/manifest.json').writeAsString(const JsonEncoder.withIndent('  ').convert({
      'totalStyles': manifest.length,
      'v2Templates': CaptionCatalog.templates.length,
      'classicPresets': 4,
      'width': width,
      'height': height,
      'fps': fps,
      'durationMs': totalMs,
      'videos': manifest,
    }));
  }, timeout: const Timeout(Duration(minutes: 10)));
}
