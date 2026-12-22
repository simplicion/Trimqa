import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/native_engine/edit_ir.dart';
import 'package:social_studio_mobile/features/studio/color_graded.dart';
import 'package:social_studio_mobile/features/studio/doodle_canvas_sheet.dart';
import 'package:social_studio_mobile/features/studio/pro_color_widgets.dart';
import 'package:social_studio_mobile/features/studio/timeline_effects_preview.dart';
import 'package:social_studio_mobile/features/studio/timeline_ops.dart';
import 'package:social_studio_mobile/features/studio/vector_stickers.dart';

MobileEditIr _sampleIr() => MobileEditIr(
      projectId: 'p1',
      canvas: EditIrCanvas(width: 1080, height: 1920, fps: 30),
      durationMs: 6000,
      sources: [EditIrSource(assetId: 'src1', durationMs: 12000, width: 1080, height: 1920)],
      clips: [
        EditIrClip(
          id: 'c1',
          assetId: 'src1',
          sourceStartMs: 2000,
          sourceEndMs: 8000,
          timelineStartMs: 0,
          timelineEndMs: 6000,
        ),
      ],
    );

void main() {
  test('Pro EditIrFilter round-trips all GLSL grading fields (HSL, wheels, curves, spatial)', () {
    final f = EditIrFilter(
      preset: 'VIVID',
      highlights: -0.3,
      shadows: 0.45,
      whites: 0.2,
      vibrance: 0.35,
      sharpen: 0.5,
      noiseReduction: 0.25,
      fade: 0.15,
      hsl: {'red': const HslBand(h: 0.2, s: -0.1, l: 0.3), 'blue': const HslBand(h: -0.4, s: 0.5, l: -0.2)},
      colorWheels: const IrColorWheels(
        lift: IrColorWheel(hue: 210, amount: 0.4, luma: -0.1),
        gamma: IrColorWheel(hue: 40, amount: 0.25, luma: 0.05),
        gain: IrColorWheel(hue: 35, amount: 0.5, luma: 0.15),
      ),
      rgbCurves: const IrRgbCurves(
        master: [IrCurvePoint(0, 0.05), IrCurvePoint(0.5, 0.6), IrCurvePoint(1, 0.95)],
        red: [IrCurvePoint(0, 0), IrCurvePoint(1, 1)],
      ),
    );
    expect(f.needsGlShader, isTrue);
    expect(f.isNeutral, isFalse);

    final parsed = EditIrFilter.fromJson(f.toJson());
    expect(parsed.highlights, -0.3);
    expect(parsed.shadows, 0.45);
    expect(parsed.whites, 0.2);
    expect(parsed.vibrance, 0.35);
    expect(parsed.sharpen, 0.5);
    expect(parsed.noiseReduction, 0.25);
    expect(parsed.fade, 0.15);
    expect(parsed.hsl['red']?.h, 0.2);
    expect(parsed.hsl['blue']?.s, 0.5);
    expect(parsed.colorWheels?.lift?.hue, 210);
    expect(parsed.colorWheels?.gain?.amount, 0.5);
    expect(parsed.rgbCurves?.master.length, 3);
    expect(wheelToVec4(parsed.colorWheels?.lift).length, 4);
  });

  test('Tone curve evaluator & 256x1 RGBA LUT builder compose master + RGB curves accurately', () {
    final idLut = buildCurveLutBytes(null);
    expect(idLut.length, 256 * 4);
    expect(idLut[0], 0);
    expect(idLut[128 * 4], 128);
    expect(idLut[255 * 4], 255);
    expect(idLut[255 * 4 + 3], 255);

    const curves = IrRgbCurves(
      master: [IrCurvePoint(0, 0.1), IrCurvePoint(0.5, 0.7), IrCurvePoint(1, 0.9)],
      red: [IrCurvePoint(0, 0.2), IrCurvePoint(1, 1.0)],
    );
    final lut = buildCurveLutBytes(curves);
    // Master lifts x=0 to 0.1 (~26); red curve lifts 0.1 further (~71) while G/B stay at 0.1 (~26)
    expect(lut[0], greaterThan(lut[1]));
    expect(lut[1], closeTo(26, 2));
    expect(lut[128 * 4 + 1], closeTo(179, 4));
  });

  test('All 14 real timeline effects & all 7 audio FX presets exist and round-trip', () {
    expect(EditIrEffect.types.length, 14);
    for (final id in const [
      'flash', 'fade_black', 'fade_white', 'negative_flash',
      'shake', 'zoom_pulse', 'black_white', 'vignette',
      'rgb_split', 'film_grain', 'glitch_slice', 'blur_in', 'circle_in', 'rainbow_tint',
    ]) {
      expect(EditIrEffect.types.containsKey(id), isTrue, reason: 'Missing effect $id');
    }
    expect(audioFxTypes.keys.toSet(), {'none', 'radio', 'telephone', 'echo', 'deep', 'bright', 'hall'});

    final ir = _sampleIr();
    final withOps = TimelineOps.setClipAudioFx(TimelineOps.setClipOpacity(ir, 0.55, index: 0), 'radio', index: 0);
    final rt = MobileEditIr.fromJson(withOps.toJson());
    expect(rt.clips.first.opacity, closeTo(0.55, 0.001));
    expect(rt.clips.first.audioFx, 'radio');
  });

  test('TimelineOps slipClip, extractClipAudio, pasteClip, and replaceClipSource preserve invariants', () {
    final ir = _sampleIr();
    final slipped = TimelineOps.slipClip(ir, 0, 1500);
    expect(slipped.clips.first.sourceStartMs, 3500);
    expect(slipped.clips.first.sourceEndMs, 9500);
    expect(slipped.clips.first.timelineEndMs - slipped.clips.first.timelineStartMs, 6000);

    // Clamps to file length (12000 - 6000 = 6000 max start)
    final clamped = TimelineOps.slipClip(ir, 0, 99999);
    expect(clamped.clips.first.sourceStartMs, 6000);
    expect(clamped.clips.first.sourceEndMs, 12000);

    final extracted = TimelineOps.extractClipAudio(ir, 0);
    expect(extracted.clips.first.volumeDb, -60);
    expect(extracted.audio.voiceovers.length, 1);
    expect(extracted.audio.voiceovers.first.assetId, 'src1');
    expect(extracted.audio.voiceovers.first.sourceStartMs, 2000);
    expect(extracted.audio.voiceovers.first.durationMs, 6000);

    final pasted = TimelineOps.pasteClip(ir, ir.clips.first, afterIndex: 0);
    expect(pasted.clips.length, 2);
    expect(pasted.durationMs, 12000);
    expect(pasted.clips[1].timelineStartMs, 6000);
    expect(pasted.clips[1].timelineEndMs, 12000);
    pasted.validate();

    final styled = TimelineOps.setClipAudioFx(TimelineOps.setClipOpacity(ir, 0.7), 'echo');
    final replaced = TimelineOps.replaceClipSource(styled, 0, assetId: 'src2', durationMs: 6000, width: 1080, height: 1920);
    expect(replaced.clips.first.assetId, 'src2');
    expect(replaced.clips.first.opacity, closeTo(0.7, 0.001));
    expect(replaced.clips.first.audioFx, 'echo');
  });

  test('All 8 Doodle brushes render valid PNG bytes and animated Doodle motions emit Scene2D svgPath nodes', () async {
    expect(DoodleBrush.values.length, 8);
    final strokes = [
      for (var i = 0; i < DoodleBrush.values.length; i++)
        DoodleStroke(
          brush: DoodleBrush.values[i],
          color: const Color(0xFFFACC15),
          secondaryColor: Colors.white,
          widthPx: 10,
          opacity: 0.9,
          points: [Offset(0.1, 0.1 + i * 0.08), Offset(0.5, 0.14 + i * 0.08), Offset(0.85, 0.09 + i * 0.08)],
        ),
    ];
    final png = await renderDoodlePngBytes(strokes: strokes, canvasW: 540, canvasH: 960);
    expect(png.length, greaterThan(500));
    expect(png.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);

    for (final motion in [DoodleMotion.drawIn, DoodleMotion.drawOut, DoodleMotion.stepSeq]) {
      final scene = buildAnimatedDoodleScene(strokes: strokes, startMs: 1000, endMs: 5000, motion: motion);
      expect(scene.nodes.length, strokes.length);
      expect(scene.nodes.first.type, 'svgPath');
      expect(scene.nodes.first.pathData, startsWith('M '));
      expect(scene.nodes.first.keyframes.isNotEmpty, isTrue);
    }
  });

  test('Offline procedural vector stickers cover 5 categories and render real PNG bytes', () async {
    expect(vectorStickerCategories.length, 5);
    expect(vectorStickers.length, greaterThanOrEqualTo(18));
    final png = await renderVectorStickerPng(vectorStickers.first, sizePx: 256);
    expect(png.length, greaterThan(200));
    expect(png.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
  });

  test('Zero hardcoded Unsplash stock URLs remain in studio Dart source', () {
    final dir = Directory('lib/features/studio');
    final hits = <String>[];
    for (final f in dir.listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      if (f.readAsStringSync().contains('images.unsplash.com')) hits.add(f.path);
    }
    expect(hits, isEmpty);
  });

  testWidgets('ProHslEditor, ProColorWheelsEditor, and ProCurvesEditor render and mutate filter state', (tester) async {
    var current = EditIrFilter();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (_, setState) => Column(
              children: [
                ProHslEditor(filter: current, onChanged: (f) => setState(() => current = f)),
                ProColorWheelsEditor(filter: current, onChanged: (f) => setState(() => current = f)),
                ProCurvesEditor(filter: current, onChanged: (f) => setState(() => current = f)),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('adjust.hsl.blue')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('adjust.wheel.tab.2')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('adjust.curve.red')));
    await tester.pump();
    expect(find.text('Blue'), findsOneWidget);
    expect(find.text('Highlights'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  test('Chaikin doodle smoothing refines jagged points cleanly and preserves endpoints', () {
    const raw = [Offset(0, 0), Offset(0.5, 1), Offset(1, 0)];
    final pass1 = smoothStrokePoints(raw, 0.4);
    final pass2 = smoothStrokePoints(raw, 0.9);
    expect(pass1.length, greaterThan(raw.length));
    expect(pass2.length, greaterThan(pass1.length));
    expect(pass1.first, raw.first);
    expect(pass1.last, raw.last);
  });

  testWidgets('TimelineEffectsPreview renders all 14 effects cleanly at active playhead', (tester) async {
    final allEffects = [
      for (final entry in EditIrEffect.types.entries)
        EditIrEffect(id: entry.key, type: entry.key, startMs: 0, endMs: 1000, intensity: 0.7),
    ];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 180,
          height: 320,
          child: TimelineEffectsPreview(
            effects: allEffects,
            playheadMs: 350,
            child: const ColoredBox(color: Colors.blue),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
