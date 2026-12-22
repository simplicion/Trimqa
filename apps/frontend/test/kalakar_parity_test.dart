import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:social_studio_mobile/core/native_engine/caption_v2.dart';
import 'package:social_studio_mobile/core/native_engine/media_engine_service.dart';
import 'package:social_studio_mobile/features/studio/caption_catalog.dart';
import 'package:social_studio_mobile/features/studio/caption_customize_sheet.dart';
import 'package:social_studio_mobile/features/studio/caption_find_replace_sheet.dart';
import 'package:social_studio_mobile/features/studio/caption_motion_picker.dart';
import 'package:social_studio_mobile/features/studio/caption_setup_sheet.dart';
import 'package:social_studio_mobile/features/studio/caption_template_apply.dart';
import 'package:social_studio_mobile/features/studio/caption_v2_painter.dart';
import 'package:social_studio_mobile/features/studio/custom_font_store.dart';
import 'package:social_studio_mobile/features/studio/secondary_captions_sheet.dart';
import 'package:social_studio_mobile/features/studio/studio_feature_flags.dart';
import 'package:social_studio_mobile/features/studio/studio_telemetry.dart';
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

  test('ExportSettings carries overlayMode and 4K maxShortSide', () {
    const def = ExportSettings.studioDefault;
    expect(def.overlayMode, 'video');
    final green = def.copyWith(overlayMode: 'green_screen', maxShortSide: 2160);
    expect(green.toArgs()['overlayMode'], 'green_screen');
    expect(green.toArgs()['maxShortSide'], 2160);
  });

  test('FOUNDER_PUNCH emphasis state keeps emerald pill box', () {
    final tpl = CaptionCatalog.byId('FOUNDER_PUNCH')!;
    final spec = CaptionSpecV2.parse(tpl.styleV2)!;
    expect(spec.active.background, isNotNull);
    expect(spec.emphasis.background, isNotNull);
    expect(spec.emphasis.background!.color, spec.active.background!.color);
  });

  test('CaptionOverrides persists fontFamily, align, and underline into style and styleV2', () {
    final tpl = CaptionCatalog.byId('FOUNDER_PUNCH')!;
    const ov = CaptionOverrides(fontFamily: 'Poppins', align: 'start', underline: true);
    final json = ov.toJson();
    final round = CaptionOverrides.fromJson(json);
    expect(round.fontFamily, 'Poppins');
    expect(round.align, 'start');
    expect(round.underline, isTrue);

    final built = CaptionTemplateApply.styleFor(tpl, overrides: round, text: 'Hello Trimqa');
    expect(built.style['fontFamily'], 'Poppins');
    expect(built.style['align'], 'start');
    expect(built.style['underline'], isTrue);
    final v2 = built.style[CaptionTemplateApply.styleV2Key] as Map<String, dynamic>;
    expect((v2['layout'] as Map)['align'], 'start');
    expect(((v2['typography'] as Map)['fonts'] as Map)['latin'], 'Poppins');
  });

  test('CustomFontEntry serializes and deserializes cleanly', () {
    const entry = CustomFontEntry(family: 'MyDisplay', path: '/data/custom_fonts/MyDisplay.ttf');
    final back = CustomFontEntry.fromJson(entry.toJson());
    expect(back?.family, 'MyDisplay');
    expect(back?.path, '/data/custom_fonts/MyDisplay.ttf');
  });

  test('Secondary dual-language captions add, update, and remove without touching primary cues', () {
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
          text: 'Aaj hum seekhenge',
          words: [EditIrWord(text: 'Aaj', startMs: 100, endMs: 600)],
          style: {'positionY': 0.72, 'fontSizePx': 56},
        ),
      ],
    );
    final withDual = applySecondaryCaptions(ir, {'cap1': 'Today we will learn'}, targetLanguage: 'en', placeAbove: false);
    expect(secondaryCaptionCount(withDual), 1);
    expect(withDual.captions.length, 2);
    final sec = withDual.captions.last;
    expect(isSecondaryCaption(sec), isTrue);
    expect(sec.text, 'Today we will learn');
    expect((sec.style['positionY'] as num).toDouble(), greaterThan(0.72));

    final cleared = removeSecondaryCaptions(withDual);
    expect(secondaryCaptionCount(cleared), 0);
    expect(cleared.captions.length, 1);
  });

  test('StudioTelemetry records events and errors in breadcrumbs', () {
    StudioTelemetry.record('test.event', {'ok': true});
    StudioTelemetry.recordError('test.op', StateError('boom'));
    final crumbs = StudioTelemetry.recentBreadcrumbs;
    expect(crumbs.any((c) => c.event == 'test.event' && c.data['ok'] == true), isTrue);
    expect(crumbs.any((c) => c.event == 'test.op.error'), isTrue);
  });

  testWidgets('CaptionCustomizeSheet forwards font, align, and underline on Apply', (tester) async {
    CaptionOverrides? applied;
    final tpl = CaptionCatalog.byId('FOUNDER_PUNCH')!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CaptionCustomizeSheet(
              template: tpl,
              initial: const CaptionOverrides(fontFamily: 'Montserrat', align: 'end', underline: true),
              brandColors: const [],
              sampleText: 'Hello Trimqa',
              scopeLabel: 'all captions',
              onApply: (o, _) => applied = o,
              onReset: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final applyBtn = find.widgetWithText(FilledButton, 'Apply');
    await tester.ensureVisible(applyBtn);
    await tester.tap(applyBtn);
    await tester.pumpAndSettle();
    expect(applied?.fontFamily, 'Montserrat');
    expect(applied?.align, 'end');
    expect(applied?.underline, isTrue);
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

    // Load real Windows Bold TTF font FIRST so header and every caption card render crisp glyphs!
    for (final candidate in [r'C:\Windows\Fonts\segoeuib.ttf', r'C:\Windows\Fonts\arialbd.ttf', r'C:\Windows\Fonts\arial.ttf']) {
      if (File(candidate).existsSync()) {
        final bytes = await File(candidate).readAsBytes();
        final loader = FontLoader('SheetSans')..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
        break;
      }
    }

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(Rect.fromLTWH(0, 0, sheetW.toDouble(), sheetH.toDouble()), Paint()..color = const Color(0xFF0A0A0D));

    final hdr = TextPainter(
      text: const TextSpan(
        text: 'TRIMQA - 52 Original Pro Caption Templates (Zero Trademarks)',
        style: TextStyle(fontFamily: 'SheetSans', color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    hdr.paint(canvas, const Offset(pad, 18));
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

  test('Render Indic & Arabic RTL sample caption sheet PNG', () async {
    for (final pair in [
      ('SheetIndic', [r'C:\Windows\Fonts\Nirmala.ttc', r'C:\Windows\Fonts\Nirmala.ttf']),
      ('SheetArabic', [r'C:\Windows\Fonts\segoeuib.ttf', r'C:\Windows\Fonts\arialbd.ttf', r'C:\Windows\Fonts\arial.ttf']),
    ]) {
      for (final p in pair.$2) {
        if (File(p).existsSync()) {
          final b = await File(p).readAsBytes();
          final loader = FontLoader(pair.$1)..addFont(Future.value(ByteData.sublistView(b)));
          await loader.load();
          break;
        }
      }
    }

    const w = 1080.0;
    const h = 760.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFF0A0A0D));

    final samples = [
      ('MUMBAI_STUDIO', 'hi', 'नमस्ते भारत Welcome', ['नमस्ते', 'भारत', 'Welcome'], 'SheetIndic'),
      ('DESI_DEVANAGARI', 'hi', 'सपने बड़े रखो', ['सपने', 'बड़े', 'रखो'], 'SheetIndic'),
      ('SOUTHERN_BOLD', 'te', 'తెలుగు క్యాప్షన్ సూపర్', ['తెలుగు', 'క్యాప్షన్', 'సూపర్'], 'SheetIndic'),
      ('FOUNDER_PUNCH', 'en', 'Mana app super bro', ['Mana', 'app', 'super'], 'SheetArabic'),
      ('CINEMA_BAR', 'ar', 'مرحبا بك في ترينمقا', ['مرحبا', 'بك', 'ترينمقا'], 'SheetArabic'),
    ];

    for (var i = 0; i < samples.length; i++) {
      final (tplId, lang, text, words, family) = samples[i];
      final y = 24.0 + i * 144.0;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(24, y, w - 48, 128), const Radius.circular(14)),
        Paint()..color = const Color(0xFF15161B),
      );
      final tpl = CaptionCatalog.byId(tplId)!;
      final lbl = TextPainter(
        text: TextSpan(
          text: '${tpl.name} ($lang)',
          style: const TextStyle(fontFamily: 'SheetArabic', color: Color(0xFFA1A1AA), fontSize: 15, fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      lbl.paint(canvas, Offset(42, y + 12));

      final spec = CaptionSpecV2.parse(tpl.styleV2)!;
      final renderer = CaptionV2Renderer(
        canvasWidth: 1080,
        fontFor: (_, weight) => TextStyle(
          fontFamily: family,
          fontWeight: FontWeight.values[((weight.clamp(100, 900)) / 100).round() - 1],
        ),
      );
      final cap = EditIrCaption(
        id: 'sample_$i',
        startMs: 0,
        endMs: 2000,
        text: text,
        language: lang,
        words: [
          for (var wi = 0; wi < words.length; wi++)
            EditIrWord(text: words[wi], startMs: wi * 600, endMs: (wi + 1) * 600, highlight: wi == words.length - 1),
        ],
        style: tpl.styleV2,
      );
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(24, y + 36, w - 48, 90));
      canvas.translate(24, y - 55);
      renderer.draw(canvas, const Size(w - 48, 260), cap, spec, 1300);
      canvas.restore();
    }

    final img = await recorder.endRecording().toImage(w.round(), h.round());
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    final outPath = r'C:\Users\saavi\.gemini\antigravity\brain\a9b44c24-f3da-4c5f-b1e5-901db6b0ace0\scratch\indic_rtl_captions_sheet.png';
    await File(outPath).writeAsBytes(bytes!.buffer.asUint8List());
    expect(File(outPath).lengthSync(), greaterThan(15000));
  });
}
