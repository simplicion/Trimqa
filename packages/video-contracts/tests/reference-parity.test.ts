import test from "node:test";
import assert from "node:assert/strict";
import { VIDEO_EFFECT_TYPES } from "../src/edit-ir.schema";
import {
  AUDIO_FX_TYPES,
  MobileEditIRSchema,
  editIRFromMobile,
  editIRFromMobileMedia,
  toMobileEditIR,
} from "../src/mobile-edit-ir";

const sources = [{ assetId: "primary", durationMs: 12000, width: 1080, height: 1920 }];

test("full bidirectional round-trip preserves pro color grading, opacity, audioFx, and all 14 effects", () => {
  const baseEditIr = editIRFromMobileMedia(
    {
      assetId: "primary",
      sourcePath: "device-asset://primary",
      durationMs: 12000,
      width: 1080,
      height: 1920,
      fps: 30,
      aspectRatio: "9:16",
    },
    "p1",
  );
  const mobile = toMobileEditIR({ editIR: baseEditIr, sources, primaryAssetId: "primary" }).editIR;

  const enriched = MobileEditIRSchema.parse({
    ...mobile,
    clips: [
      {
        ...mobile.clips[0],
        opacity: 0.65,
        audioFx: "radio",
        filter: {
          preset: "CINEMATIC_TEAL_ORANGE",
          brightness: 1.05,
          contrast: 1.15,
          saturation: 1.1,
          exposure: 0.25,
          temperature: 0.2,
          tint: -0.1,
          vignette: 0.3,
          fade: 0.2,
          highlights: -0.35,
          shadows: 0.4,
          whites: 0.15,
          vibrance: 0.3,
          sharpen: 0.45,
          noiseReduction: 0.25,
          hsl: {
            red: { h: 0.1, s: 0.2, l: -0.1 },
            blue: { h: -0.25, s: 0.4, l: 0.05 },
          },
          colorWheels: {
            lift: { hue: 210, amount: 0.3, luma: -0.1 },
            gamma: { hue: 40, amount: 0.2, luma: 0.05 },
            gain: { hue: 30, amount: 0.4, luma: 0.1 },
          },
          rgbCurves: {
            master: [
              { x: 0, y: 0.05 },
              { x: 0.5, y: 0.6 },
              { x: 1, y: 0.95 },
            ],
            red: [
              { x: 0, y: 0 },
              { x: 1, y: 1 },
            ],
          },
        },
      },
    ],
    effects: VIDEO_EFFECT_TYPES.map((type, idx) => ({
      id: `fx_${idx}`,
      type,
      startMs: idx * 500,
      endMs: idx * 500 + 400,
      intensity: 0.7,
    })),
  });

  // Forward -> canonical EditIR -> back to MobileEditIR
  const canonical = editIRFromMobile(enriched);
  const back = toMobileEditIR({ editIR: canonical, sources, primaryAssetId: "primary" }).editIR;

  assert.equal(VIDEO_EFFECT_TYPES.length, 14);
  assert.equal(AUDIO_FX_TYPES.length, 7);
  assert.equal(back.effects?.length, 14);
  assert.deepEqual(
    back.effects?.map((e) => e.type),
    [...VIDEO_EFFECT_TYPES],
  );

  const c = back.clips[0];
  assert.equal(c.opacity, 0.65);
  assert.equal(c.audioFx, "radio");
  const f = c.filter!;
  assert.ok(Math.abs((f.fade ?? 0) - 0.2) < 1e-6);
  assert.ok(Math.abs((f.highlights ?? 0) - -0.35) < 1e-6);
  assert.ok(Math.abs((f.shadows ?? 0) - 0.4) < 1e-6);
  assert.ok(Math.abs((f.whites ?? 0) - 0.15) < 1e-6);
  assert.ok(Math.abs((f.vibrance ?? 0) - 0.3) < 1e-6);
  assert.ok(Math.abs((f.sharpen ?? 0) - 0.45) < 1e-6);
  assert.ok(Math.abs((f.noiseReduction ?? 0) - 0.25) < 1e-6);
  assert.deepEqual(f.hsl?.red, { h: 0.1, s: 0.2, l: -0.1 });
  assert.deepEqual(f.hsl?.blue, { h: -0.25, s: 0.4, l: 0.05 });
  assert.equal(f.colorWheels?.lift?.hue, 210);
  assert.equal(f.colorWheels?.gain?.amount, 0.4);
  assert.equal(f.rgbCurves?.master?.length, 3);
});
