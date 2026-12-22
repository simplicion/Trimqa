import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:social_studio_mobile/core/native_engine/caption_v2.dart';
import 'package:social_studio_mobile/core/native_engine/media_engine_service.dart';
import 'package:social_studio_mobile/features/studio/caption_catalog.dart';
import 'package:social_studio_mobile/features/studio/caption_find_replace_sheet.dart';
import 'package:social_studio_mobile/features/studio/caption_motion_picker.dart';
import 'package:social_studio_mobile/features/studio/caption_setup_sheet.dart';
import 'package:social_studio_mobile/features/studio/caption_v2_painter.dart';
import 'package:social_studio_mobile/features/studio/studio_feature_flags.dart';
import 'package:social_studio_mobile/features/studio/text_motion.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  test('StudioFeatureFlags V1 launch defaults gate AI 2D & heavy editor', () {
    StudioFeatureFlags.resetDefaults();
    expect(StudioFeatureFlags.ai2dVideo, isFalse);
    expect(StudioFeatureFlags.advancedEditor, isFalse);
    expect(StudioFeatureFlags.subjectMasking, isFalse);
    expect(StudioFeatureFlags.communityTemplates, isTrue);
    expect(StudioFeatureFlags.secondaryCaptions, isTrue);
  });

  test('CaptionCatalog ships 52 original pro templates with zero trademarks', () {
    expect(CaptionCatalog.templates.length, 52);
    final forbidden = ['kalakar', 'hormozi', 'mrbeast', 'mr beast', 'ali abdaal', 'iman gadzhi', 'shamani'];
    for (final t in CaptionCatalog.templates) {
      final hay = '${t.name} ${t.description}'.toLowerCase();
      for (final bad in forbidden) {
        expect(hay.contains(bad), isFalse, reason: '${t.id} contains "$bad"');
      }
    }
    for (final id in [
      'FOUNDER_PUNCH',
      'MUMBAI_STUDIO',
      'DECCAN_GLOW',
      'DELHI_EDITORIAL',
      'ZERO_GRAVITY',
      'RETRO_PIXEL',
      'LIQUID_GLASS',
      'UNDERLINE_SLIDE',
      'DOUBLE_ECHO',
      'MINIMAL_WHISPER',
      'CINEMA_BAR',
      'DESI_DEVANAGARI',
      'SOUTHERN_BOLD',
      'SCRIBBLE_MONO',
      'DEEP_GLOW',
      'BLACK_PUNCH',
    ]) {
      expect(CaptionCatalog.byId(id), isNotNull, reason: 'Missing $id');
    }
  });

  test('ExportSettings carries overlayMode for Green/Blue screen exports', () {
    const def = ExportSettings.studioDefault;
    expect(def.overlayMode, 'video');
    final green = def.copyWith(overlayMode: 'green_screen', maxShortSide: 1080);
    expect(green.toArgs()['overlayMode'], 'green_screen');
    expect(green.toArgs()['maxShortSide'], 1080);
  });

  test('Expanded TextMotion In/Hold/Out parity math', () {
    final slam0 = textMotionAt({'enter': {'type': 'slam', 'durationMs': 400}}, 0, 2000, 0);
    final slamMid = textMotionAt({'enter': {'type': 'slam', 'durationMs': 400}}, 0, 2000, 100);
    final slamEnd = textMotionAt({'enter': {'type': 'slam', 'durationMs': 400}}, 0, 2000, 600);
    expect(slam0.scale, greaterThan(1.8));
    expect(slamMid.scale, lessThan(slam0.scale));
    expect(slamEnd.scale, closeTo(1.0, 1e-6));

    final blurStart = textMotionAt({'enter': {'type': 'blur_rise', 'durationMs': 400}}, 0, 2000, 0);
    final blurEnd = textMotionAt({'enter': {'type': 'blur_rise', 'durationMs': 400}}, 0, 2000, 500);
    expect(blurStart.blurPx, greaterThan(5.0));
    expect(blurStart.dy, greaterThan(0.03));
    expect(blurEnd.blurPx, closeTo(0.0, 1e-6));

    final hook = textMotionAt({'enter': {'type': 'hook_left', 'durationMs': 400}}, 0, 2000, 0);
    expect(hook.skewXDeg.abs(), greaterThan(5.0));

    final rain1 = textMotionAt({'loop': {'type': 'rainbow', 'periodMs': 1000}}, 0, 2000, 250);
    final rain2 = textMotionAt({'loop': {'type': 'rainbow', 'periodMs': 1000}}, 0, 2000, 500);
    expect(rain1.hueShiftDeg, closeTo(90.0, 1e-3));
    expect(rain2.hueShiftDeg, closeTo(180.0, 1e-3));
  });

  test('parseSrtToCaptions handles BOM, CRLF, HTML tags, and word timing', () {
    const raw = '\uFEFF1\r\n00:00:00,500 --> 00:00:02,500\r\n<i>Hello</i> Trimqa\r\nCreators!\r\n\r\n'
        '2\r\n00:00:03,000 --> 00:00:05,000\r\nNext line here\r\n';
    final caps = parseSrtToCaptions(raw);
    expect(caps.length, 2);
    expect(caps.first.text, 'Hello Trimqa Creators!');
    expect(caps.first.startMs, 500);
    expect(caps.first.endMs, 2500);
    expect(caps.first.words.length, 3);
    expect(caps.first.words.first.startMs, 500);
    expect(caps.first.words.last.endMs, 2500);
  });

  test('replaceInCaptions replaces words globally while preserving timestamps', () {
    final ir = MobileEditIr(
      projectId: 'p1',
      canvas: EditIrCanvas(width: 1080, height: 1920, fps: 30),
      durationMs: 4000,
      clips: [EditIrClip(id: 'c1', assetId: 'a1', sourceStartMs: 0, sourceEndMs: 4000, timelineStartMs: 0, timelineEndMs: 4000)],
      captions: [
        EditIrCaption(
          id: 'cap1',
          startMs: 100,
          endMs: 1800,
          text: 'Welcome to oldname studio',
          words: [
            EditIrWord(text: 'Welcome', startMs: 100, endMs: 600),
            EditIrWord(text: 'to', startMs: 600, endMs: 800),
            EditIrWord(text: 'oldname', startMs: 800, endMs: 1400),
            EditIrWord(text: 'studio', startMs: 1400, endMs: 1800),
          ],
        ),
      ],
    );
    final res = replaceInCaptions(ir, query: 'OldName', replacement: 'Trimqa', caseSensitive: false);
    expect(res.count, 1);
    expect(res.ir.captions.first.text, 'Welcome to Trimqa studio');
    expect(res.ir.captions.first.words[2].text, 'Trimqa');
    expect(res.ir.captions.first.words[2].startMs, 800);
    expect(res.ir.captions.first.words[2].endMs, 1400);
  });

  testWidgets('CaptionMotionPickerSheet switches In / Hold / Out tabs and applies selection', (tester) async {
    CaptionMotionSelection? applied;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CaptionMotionPickerSheet(
            initial: const CaptionMotionSelection(),
            animate: false,
            onApply: (s) => applied = s,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('motion.in.slam')), 120, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('motion.in.slam')));
    await tester.pump();
    await tester.tap(find.textContaining('Hold ('));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('motion.hold.rainbow')), 120, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(const Key('motion.hold.rainbow')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('motion.apply')));
    await tester.pumpAndSettle();
    expect(applied?.enterType, 'slam');
    expect(applied?.holdType, 'rainbow');
  });

  testWidgets('CaptionSetupSheet renders Hinglish flow and returns setup result', (tester) async {
    CaptionSetupResult? got;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () async => got = await showCaptionSetupSheet(ctx, initialLanguage: 'hi'),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Language Settings'), findsOneWidget);
    expect(find.byKey(const Key('captionSetup.importSrt')), findsOneWidget);
    expect(find.byKey(const Key('captionSetup.enhanceAudio')), findsOneWidget);
    expect(find.byKey(const Key('captionSetup.autoEmojis')), findsOneWidget);
    await tester.tap(find.byKey(const Key('captionSetup.generate')));
    await tester.pumpAndSettle();
    expect(got?.languageCode, 'hi');
    expect(got?.scriptMode, 'roman_mix');
    expect(got?.enhanceAudio, isTrue);
  });

  test('Render visual contact sheet PNG of all 52 CaptionCatalog templates', () async {
    const cols = 4;
    const cellW = 340.0;
    const cellH = 148.0;
    const pad = 16.0;
    final rows = (CaptionCatalog.templates.length / cols).ceil();
    final sheetW = (cols * cellW + (cols + 1) * pad).round();
    final sheetH = (rows * cellH + (rows + 1) * pad + 64).round();

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(Rect.fromLTWH(0, 0, sheetW.toDouble(), sheetH.toDouble()), Paint()..color = const Color(0xFF0A0A0D));

    final hdr = TextPainter(
      text: const TextSpan(
        text: 'TRIMQA — 52 Original Pro Caption Templates (Zero Trademarks)',
        style: TextStyle(fontFamily: 'SheetSans', color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    hdr.paint(canvas, const Offset(pad, 18));

    // Load real Windows Bold TTF font so every caption card renders crisp real glyphs!
    for (final candidate in [r'C:\Windows\Fonts\segoeuib.ttf', r'C:\Windows\Fonts\arialbd.ttf', r'C:\Windows\Fonts\arial.ttf']) {
      if (File(candidate).existsSync()) {
        final bytes = await File(candidate).readAsBytes();
        final loader = FontLoader('SheetSans')..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
        break;
      }
    }
    final sampleWords = [
      EditIrWord(text: 'Welcome', startMs: 0, endMs: 450),
      EditIrWord(text: 'to', startMs: 450, endMs: 700),
      EditIrWord(text: 'Trimqa', startMs: 700, endMs: 1400, highlight: true),
    ];
    final renderer = CaptionV2Renderer(
      canvasWidth: 1080,
      fontFor: (_, weight) => TextStyle(
        fontFamily: 'SheetSans',
        fontWeight: FontWeight.values[((weight.clamp(100, 900)) / 100).round() - 1],
      ),
    );

    for (var i = 0; i < CaptionCatalog.templates.length; i++) {
      final t = CaptionCatalog.templates[i];
      final col = i % cols;
      final row = i ~/ cols;
      final x = pad + col * (cellW + pad);
      final y = 64 + pad + row * (cellH + pad);
      final rect = Rect.fromLTWH(x, y, cellW, cellH);

      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(14)),
        Paint()..color = const Color(0xFF15161B),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(14)),
        Paint()
          ..color = const Color(0xFF27272A)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );

      final lbl = TextPainter(
        text: TextSpan(
          text: '${i + 1}. ${t.name}',
          style: const TextStyle(fontFamily: 'SheetSans', color: Color(0xFFA1A1AA), fontSize: 13, fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: cellW - 20);
      lbl.paint(canvas, Offset(x + 12, y + 10));

      final spec = CaptionSpecV2.parse(t.styleV2);
      if (spec != null) {
        final previewCap = EditIrCaption(
          id: t.id,
          startMs: 0,
          endMs: 2000,
          text: 'Welcome to Trimqa',
          words: sampleWords,
          style: t.styleV2,
        );
        canvas.save();
        canvas.clipRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x + 4, y + 32, cellW - 8, cellH - 38), const Radius.circular(10)));
        canvas.translate(x, y - cellH * 0.50);
        renderer.draw(canvas, const Size(cellW, cellH * 1.9), previewCap, spec, 1150);
        canvas.restore();
      }
    }

    final img = await recorder.endRecording().toImage(sheetW, sheetH);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    final outPath = r'C:\Users\saavi\.gemini\antigravity\brain\a9b44c24-f3da-4c5f-b1e5-901db6b0ace0\scratch\all_52_templates_sheet.png';
    await File(outPath).writeAsBytes(bytes!.buffer.asUint8List());
    expect(File(outPath).lengthSync(), greaterThan(20000));
  });
}
