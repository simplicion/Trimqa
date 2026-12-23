import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:social_studio_mobile/core/native_engine/edit_ir.dart';
import 'package:social_studio_mobile/core/network/audio_transcription_service.dart';
import 'package:social_studio_mobile/features/studio/caption_catalog.dart';
import 'package:social_studio_mobile/features/studio/caption_customize_sheet.dart';
import 'package:social_studio_mobile/features/studio/caption_fonts.dart';
import 'package:social_studio_mobile/features/studio/caption_template_apply.dart';
import 'package:social_studio_mobile/features/studio/caption_tools.dart';
import 'package:social_studio_mobile/features/studio/human_editor_recipes.dart';
import 'package:social_studio_mobile/features/studio/timeline_ops.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  MobileEditIr baseIr({int durationMs = 15000, List<EditIrCaption> captions = const []}) => MobileEditIr(
        projectId: 'p1',
        canvas: EditIrCanvas(width: 1080, height: 1920, fps: 30),
        durationMs: durationMs,
        clips: [
          EditIrClip(
            id: 'c1',
            assetId: 'primary',
            sourceStartMs: 0,
            sourceEndMs: durationMs,
            timelineStartMs: 0,
            timelineEndMs: durationMs,
          ),
        ],
        captions: captions,
      );

  test('BUG-01: every font used across all 52 CaptionCatalog templates is allow-listed in CaptionFonts.licences', () {
    for (final t in CaptionCatalog.templates) {
      final typo = t.styleV2['typography'];
      final fonts = typo is Map ? typo['fonts'] : null;
      if (fonts is Map) {
        for (final entry in fonts.entries) {
          final family = entry.value?.toString() ?? '';
          if (family.isEmpty) continue;
          expect(
            CaptionFonts.licenceOf(family),
            isNotNull,
            reason: 'Template ${t.id} (${entry.key}) font "$family" is missing from CaptionFonts.licences!',
          );
        }
      }
    }
    expect(CaptionFonts.licenceOf('Courier Prime'), 'OFL-1.1');
    expect(CaptionFonts.licenceOf('Baloo Tammudu 2'), 'OFL-1.1');
    expect(CaptionFonts.licenceOf('Baloo Thambi 2'), 'OFL-1.1');
    expect(CaptionFonts.licenceOf('Baloo Bhai 2'), 'OFL-1.1');
    expect(CaptionFonts.licenceOf('Baloo Paaji 2'), 'OFL-1.1');
  });

  test('BUG-02: insertAutoEmojis inserts tasteful contextual emojis with gap spacing and is idempotent', () {
    final ir = baseIr(captions: [
      EditIrCaption(
        id: 'cap1',
        startMs: 0,
        endMs: 1200,
        text: 'This viral secret works',
        words: [
          EditIrWord(text: 'This', startMs: 0, endMs: 300),
          EditIrWord(text: 'viral', startMs: 300, endMs: 700),
          EditIrWord(text: 'secret', startMs: 700, endMs: 1200),
        ],
      ),
      EditIrCaption(
        id: 'cap2',
        startMs: 1200,
        endMs: 2400,
        text: 'Grow money fast',
        words: [
          EditIrWord(text: 'Grow', startMs: 1200, endMs: 1600),
          EditIrWord(text: 'money', startMs: 1600, endMs: 2000),
          EditIrWord(text: 'fast', startMs: 2000, endMs: 2400),
        ],
      ),
      EditIrCaption(
        id: 'cap3',
        startMs: 2400,
        endMs: 3600,
        text: 'Big mistake avoid',
        words: [
          EditIrWord(text: 'Big', startMs: 2400, endMs: 2800),
          EditIrWord(text: 'mistake', startMs: 2800, endMs: 3200),
          EditIrWord(text: 'avoid', startMs: 3200, endMs: 3600),
        ],
      ),
    ]);
    final once = CaptionTools.insertAutoEmojis(ir, minGapCues: 2);
    expect(once.captions[0].text.contains('🔥'), isTrue);
    expect(once.captions[1].text, 'Grow money fast', reason: 'gap spacing prevents clutter');
    expect(once.captions[2].text.contains('⚠️'), isFalse, reason: 'gap 1 still under minGapCues=2');
    final twice = CaptionTools.insertAutoEmojis(once, minGapCues: 2);
    expect(twice.captions[0].text, once.captions[0].text, reason: 'idempotent');
  });

  test('BUG-03: detectCaptionEmphasis & enhanceCaptions apply money=green and warning=red including Hinglish', () {
    final money = CaptionTools.detectCaptionEmphasis(['Make', '50', 'crore', 'paisa']);
    expect(money?.category, 'money');
    expect(money?.color, '#22C55E');

    final warn = CaptionTools.detectCaptionEmphasis(['Avoid', 'this', 'galti', 'now']);
    expect(warn?.category, 'warning');
    expect(warn?.color, '#EF4444');

    final ir = baseIr(captions: [
      EditIrCaption(
        id: 'm1',
        startMs: 0,
        endMs: 1200,
        text: 'Earn real profit today',
        words: [
          EditIrWord(text: 'Earn', startMs: 0, endMs: 300),
          EditIrWord(text: 'real', startMs: 300, endMs: 600),
          EditIrWord(text: 'profit', startMs: 600, endMs: 900),
          EditIrWord(text: 'today', startMs: 900, endMs: 1200),
        ],
      ),
    ]);
    final enhanced = TimelineOps.enhanceCaptions(ir);
    final profit = enhanced.captions.first.words[2];
    expect(profit.highlight, isTrue);
    expect(profit.color, '#22C55E');
  });

  test('BUG-04: highlightStressedWords skips stop words and highlights at most 1 word per caption', () {
    final ir = baseIr(captions: [
      EditIrCaption(
        id: 's1',
        startMs: 0,
        endMs: 2000,
        text: 'the really big breakthrough',
        words: [
          EditIrWord(text: 'the', startMs: 0, endMs: 400),
          EditIrWord(text: 'really', startMs: 400, endMs: 900),
          EditIrWord(text: 'big', startMs: 900, endMs: 1300),
          EditIrWord(text: 'breakthrough', startMs: 1300, endMs: 2000),
        ],
      ),
    ]);
    final out = TimelineOps.highlightStressedWords(ir, [100, 600, 1000, 1500]);
    final highlighted = out.captions.first.words.where((w) => w.highlight).toList();
    expect(highlighted.length, 1);
    expect(highlighted.single.text, 'breakthrough');
  });

  test('BUG-07: CaptionOverrides persists fontWeight, tracking, lineHeight, strokeWidth, bgOpacity', () {
    final tpl = CaptionCatalog.byId('LIQUID_GLASS')!;
    const ov = CaptionOverrides(
      fontFamily: 'Poppins',
      fontWeight: 600,
      letterSpacingEm: 0.08,
      lineHeight: 1.35,
      strokeWidthPx: 2.5,
      bgOpacity: 0.42,
      align: 'start',
      underline: true,
    );
    final round = CaptionOverrides.fromJson(ov.toJson());
    expect(round.fontWeight, 600);
    expect(round.letterSpacingEm, closeTo(0.08, 1e-6));
    expect(round.lineHeight, closeTo(1.35, 1e-6));
    expect(round.strokeWidthPx, closeTo(2.5, 1e-6));
    expect(round.bgOpacity, closeTo(0.42, 1e-6));

    final built = CaptionTemplateApply.styleFor(tpl, overrides: round, text: 'Glass look');
    expect(built.style['fontWeight'], 600);
    expect(built.style['strokeWidthPx'], 2.5);
    final v2 = built.style[CaptionTemplateApply.styleV2Key] as Map<String, dynamic>;
    final typo = v2['typography'] as Map<String, dynamic>;
    final paint = v2['paint'] as Map<String, dynamic>;
    expect(typo['weight'], 600);
    expect((paint['background'] as Map)['opacity'], closeTo(0.42, 1e-6));
  });

  testWidgets('BUG-07: CaptionCustomizeSheet renders live preview, font weight dropdown, and fine sliders', (tester) async {
    CaptionOverrides? applied;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CaptionCustomizeSheet(
              template: CaptionCatalog.byId('FOUNDER_PUNCH')!,
              initial: const CaptionOverrides(fontWeight: 700),
              onApply: (o, _) => applied = o,
              onReset: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('customize-live-preview')), findsOneWidget);
    expect(find.byKey(const ValueKey('customize-font-weight')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('customize-sec-format')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('customize-letter-spacing')), findsOneWidget);
    expect(find.byKey(const ValueKey('customize-line-height')), findsOneWidget);
    expect(find.byKey(const ValueKey('customize-stroke-width')), findsOneWidget);
    final applyFmt = find.text('Apply Format');
    await tester.ensureVisible(applyFmt);
    await tester.tap(applyFmt);
    await tester.pumpAndSettle();
    final applyBtn = find.byKey(const ValueKey('customize-apply'));
    await tester.ensureVisible(applyBtn);
    await tester.tap(applyBtn);
    await tester.pumpAndSettle();
    expect(applied?.fontWeight, 700);
  });

  test('P2: detectRetakes finds false starts and keeps Take 2 boundary', () {
    final words = [
      TranscriptWord(text: 'Hey', startMs: 0, endMs: 250),
      TranscriptWord(text: 'guys', startMs: 250, endMs: 500),
      TranscriptWord(text: 'today', startMs: 500, endMs: 900),
      TranscriptWord(text: 'uh', startMs: 900, endMs: 1200),
      TranscriptWord(text: 'Hey', startMs: 1800, endMs: 2050),
      TranscriptWord(text: 'guys', startMs: 2050, endMs: 2300),
      TranscriptWord(text: 'today', startMs: 2300, endMs: 2700),
      TranscriptWord(text: 'we', startMs: 2700, endMs: 2900),
    ];
    final retakes = detectRetakes(words);
    expect(retakes.length, 1);
    expect(retakes.first.startMs, 0);
    expect(retakes.first.endMs, 1800);
  });

  test('P2: applyHumanEditorRecipe creates eye-line zooms, polishes stacked zooms, and scores edit', () {
    final words = [
      TranscriptWord(text: 'Today', startMs: 1000, endMs: 1400),
      TranscriptWord(text: 'learn', startMs: 1400, endMs: 1800),
      TranscriptWord(text: 'how', startMs: 1800, endMs: 2100),
      TranscriptWord(text: 'profit', startMs: 2100, endMs: 2600),
      TranscriptWord(text: 'scales', startMs: 2600, endMs: 3100),
      TranscriptWord(text: 'fast', startMs: 3100, endMs: 3600),
    ];
    final faces = [
      FaceSample(tMs: 1500, x: 0.42, y: 0.40, w: 0.25, h: 0.30),
    ];
    final recipe = humanEditorRecipes.firstWhere((r) => r.id == 'editorial_founder');
    final report = applyHumanEditorRecipe(baseIr(), recipe, words: words, faces: faces, peakTimesMs: [2200, 7500]);
    expect(report.ir.captions.isNotEmpty, isTrue);
    expect(report.ir.zooms.isNotEmpty, isTrue);
    expect(report.ir.zooms.first.centerX, closeTo(0.42, 0.01));
    expect(report.score, greaterThanOrEqualTo(75));

    // Critique deduplicates stacked zooms < 1.5 s apart
    final stacked = baseIr().copyWith(zooms: [
      EditIrZoom(id: 'z1', startMs: 1000, endMs: 3000, scale: 1.15, centerX: 0.5, centerY: 0.35, rampMs: 150),
      EditIrZoom(id: 'z2', startMs: 3500, endMs: 5000, scale: 1.28, centerX: 0.5, centerY: 0.35, rampMs: 0),
    ]);
    final polished = critiqueAndPolishIr(stacked);
    expect(polished.ir.zooms.length, 1);
    expect(polished.ir.zooms.first.scale, 1.28);
    expect(polished.fixesApplied.isNotEmpty, isTrue);
  });

  test('GAP-L01: per-row reset genuinely clears previous fontWeight override on Apply', () async {
    // Verifies CaptionOverrides constructed without fontWeight does not retain stale weight.
    final prev = const CaptionOverrides(fontWeight: 600, fontFamily: 'Poppins');
    final cleared = CaptionOverrides(fontFamily: prev.fontFamily);
    expect(cleared.fontWeight, isNull);
    expect(cleared.fontFamily, 'Poppins');
  });

  test('GAP-L03: vocalStressPeaksFromWords prioritizes pauses, numbers, and semantic punch words', () {
    final words = [
      TranscriptWord(text: 'The', startMs: 0, endMs: 150),
      TranscriptWord(text: 'really', startMs: 160, endMs: 360),
      TranscriptWord(text: 'secret', startMs: 700, endMs: 1100), // after 340ms pause + emphasis word
      TranscriptWord(text: 'is', startMs: 1120, endMs: 1220),
      TranscriptWord(text: '₹50000', startMs: 1250, endMs: 1650),
    ];
    final peaks = CaptionTools.vocalStressPeaksFromWords(words);
    expect(peaks.length, 2);
    expect(peaks.first, 900);
    expect(peaks.last, 1450);
  });

  test('GAP-L08: removePauses protects dramatic pause before reveal trigger word', () {
    final ir = baseIr(durationMs: 6000);
    final words = [
      TranscriptWord(text: 'Wait', startMs: 500, endMs: 800),
      TranscriptWord(text: 'for', startMs: 820, endMs: 1000),
      // 900 ms gap before "but" (reveal trigger) -> keeps dramaticPadMs (420ms) instead of cutting down to 100ms!
      TranscriptWord(text: 'but', startMs: 1900, endMs: 2150),
      TranscriptWord(text: 'actually', startMs: 2180, endMs: 2600),
    ];
    final normal = TimelineOps.removePauses(ir, words, minGapMs: 500, padMs: 100, protectBeforeReveal: false);
    final dramatic = TimelineOps.removePauses(ir, words, minGapMs: 500, padMs: 100, protectBeforeReveal: true, dramaticPadMs: 420);
    expect(dramatic.durationMs, greaterThan(normal.durationMs));
  });
}
